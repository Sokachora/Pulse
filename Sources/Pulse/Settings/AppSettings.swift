import Combine
import Foundation
import ServiceManagement

enum MenuBarMetric: String, CaseIterable, Identifiable, Sendable {
    case iconOnly
    case cpu
    case memory
    case network
    case cpuAndMemory

    var id: String { rawValue }

    var title: String {
        switch self {
        case .iconOnly: return "仅图标"
        case .cpu: return "CPU"
        case .memory: return "内存"
        case .network: return "网络"
        case .cpuAndMemory: return "CPU + 内存"
        }
    }
}

/// User-facing preferences, persisted in UserDefaults.
///
/// Kept as an ObservableObject instead of scattered @AppStorage so the menu
/// bar controller, the sampling engine and the SwiftUI views all react to the
/// same values.
@MainActor
final class AppSettings: ObservableObject {
    private enum Keys {
        static let menuBarMetric = "pulse.menuBarMetric"
        static let menuBarChart = "pulse.menuBarChart"
        static let visibleInterval = "pulse.visibleInterval"
        static let idleInterval = "pulse.idleInterval"
        static let notificationsEnabled = "pulse.notificationsEnabled"
        static let curvePoints = "pulse.fanCurvePoints"
        static let selectedFanIndex = "pulse.selectedFanIndex"
        static let processSort = "pulse.processSort"
        static let historyRetentionDays = "pulse.historyRetentionDays"
        static let historyRange = "pulse.historyRange"
    }

    static let visibleIntervalChoices: [Double] = [1, 2, 3, 5]
    static let idleIntervalChoices: [Double] = [5, 10, 15]
    static let historyRetentionChoices: [Int] = [1, 7]

    private let defaults: UserDefaults

    @Published var menuBarMetric: MenuBarMetric {
        didSet { defaults.set(menuBarMetric.rawValue, forKey: Keys.menuBarMetric) }
    }

    @Published var menuBarChart: Bool {
        didSet { defaults.set(menuBarChart, forKey: Keys.menuBarChart) }
    }

    /// Sampling interval while the popover is open, in seconds.
    @Published var visibleInterval: Double {
        didSet { defaults.set(visibleInterval, forKey: Keys.visibleInterval) }
    }

    /// Sampling interval while the popover is closed, in seconds.
    @Published var idleInterval: Double {
        didSet { defaults.set(idleInterval, forKey: Keys.idleInterval) }
    }

    @Published private(set) var notificationsEnabled: Bool {
        didSet { defaults.set(notificationsEnabled, forKey: Keys.notificationsEnabled) }
    }

    @Published var curvePoints: [FanCurvePoint] {
        didSet { saveCurve() }
    }

    @Published var selectedFanIndex: Int {
        didSet { defaults.set(selectedFanIndex, forKey: Keys.selectedFanIndex) }
    }

    /// Sort order for the process list. Kept here so switching tabs no longer
    /// resets it when the tab's view is rebuilt.
    @Published var processSort: ProcessSort {
        didSet { defaults.set(processSort.rawValue, forKey: Keys.processSort) }
    }

    /// How many days of samples to keep on disk (1 or 7).
    @Published var historyRetentionDays: Int {
        didSet { defaults.set(historyRetentionDays, forKey: Keys.historyRetentionDays) }
    }

    /// Time window shown by the overview trend chart.
    @Published var historyRange: HistoryRange {
        didSet { defaults.set(historyRange.rawValue, forKey: Keys.historyRange) }
    }

    @Published private(set) var launchAtLogin: Bool
    @Published private(set) var launchAtLoginMessage: String?
    @Published private(set) var notificationMessage: String?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Keys.menuBarMetric: MenuBarMetric.cpu.rawValue,
            Keys.menuBarChart: true,
            Keys.visibleInterval: 1.0,
            Keys.idleInterval: 5.0,
            Keys.notificationsEnabled: false,
            Keys.selectedFanIndex: 0,
            Keys.processSort: ProcessSort.memory.rawValue,
            Keys.historyRetentionDays: 1,
            Keys.historyRange: HistoryRange.minute.rawValue,
        ])

        let storedMetric = defaults.string(forKey: Keys.menuBarMetric) ?? ""
        self.menuBarMetric = MenuBarMetric(rawValue: storedMetric) ?? .cpu
        self.menuBarChart = defaults.bool(forKey: Keys.menuBarChart)
        self.visibleInterval = Self.clamp(
            defaults.double(forKey: Keys.visibleInterval),
            choices: Self.visibleIntervalChoices,
            fallback: 1
        )
        self.idleInterval = Self.clamp(
            defaults.double(forKey: Keys.idleInterval),
            choices: Self.idleIntervalChoices,
            fallback: 5
        )
        self.notificationsEnabled = defaults.bool(forKey: Keys.notificationsEnabled)
        self.selectedFanIndex = max(0, defaults.integer(forKey: Keys.selectedFanIndex))
        self.processSort = ProcessSort(
            rawValue: defaults.string(forKey: Keys.processSort) ?? ""
        ) ?? .memory
        self.historyRetentionDays = Self.historyRetentionChoices.contains(
            defaults.integer(forKey: Keys.historyRetentionDays)
        ) ? defaults.integer(forKey: Keys.historyRetentionDays) : 1
        self.historyRange = HistoryRange(
            rawValue: defaults.string(forKey: Keys.historyRange) ?? ""
        ) ?? .minute
        self.curvePoints = Self.loadCurve(defaults)
        self.launchAtLogin = LaunchAtLogin.isOn
    }

    // MARK: - Launch at login

    var launchAtLoginPendingApproval: Bool {
        LaunchAtLogin.requiresApproval
    }

    func refreshLaunchAtLoginStatus() {
        launchAtLogin = LaunchAtLogin.isOn
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LaunchAtLogin.setEnabled(enabled)
            launchAtLogin = LaunchAtLogin.isOn
            if enabled && LaunchAtLogin.requiresApproval {
                launchAtLoginMessage = "已添加登录项，请在系统设置 → 通用 → 登录项 中允许 Pulse。"
            } else {
                launchAtLoginMessage = enabled ? "已设置为登录时启动。" : "已取消登录时启动。"
            }
        } catch {
            launchAtLogin = LaunchAtLogin.isOn
            launchAtLoginMessage = "设置失败：\(error.localizedDescription)"
        }
    }

    // MARK: - Notifications

    func setNotificationsEnabled(_ enabled: Bool) {
        guard enabled else {
            notificationsEnabled = false
            notificationMessage = nil
            return
        }

        UserNotifier.shared.requestAuthorization { [weak self] granted, error in
            guard let self else { return }
            self.notificationsEnabled = granted
            if granted {
                self.notificationMessage = "已开启。内存压力持续 5 分钟时会提醒一次，最多每 30 分钟一次。"
            } else {
                self.notificationMessage = error
                    ?? "系统未授予通知权限，可在系统设置 → 通知 → Pulse 中开启。"
            }
        }
    }

    // MARK: - Persistence helpers

    private func saveCurve() {
        let encoded = curvePoints.map { [$0.temperature, $0.rpm] }
        defaults.set(encoded, forKey: Keys.curvePoints)
    }

    private static func loadCurve(_ defaults: UserDefaults) -> [FanCurvePoint] {
        guard let raw = defaults.array(forKey: Keys.curvePoints) as? [[Double]] else {
            return FanCurvePoint.defaults
        }
        let points = raw.compactMap { pair -> FanCurvePoint? in
            guard pair.count == 2, pair[0].isFinite, pair[1].isFinite else { return nil }
            return FanCurvePoint(temperature: pair[0], rpm: pair[1])
        }
        return points.count >= 2 ? points : FanCurvePoint.defaults
    }

    private static func clamp(_ value: Double, choices: [Double], fallback: Double) -> Double {
        choices.contains(value) ? value : fallback
    }
}

enum LaunchAtLogin {
    static var isSupported: Bool {
        Bundle.main.bundleIdentifier != nil
    }

    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// True while the item is registered but waiting for the user's approval in
    /// System Settings; the toggle should stay on in that state.
    static var isOn: Bool {
        let status = SMAppService.mainApp.status
        return status == .enabled || status == .requiresApproval
    }

    static var requiresApproval: Bool {
        SMAppService.mainApp.status == .requiresApproval
    }

    static func setEnabled(_ enabled: Bool) throws {
        guard isSupported else { throw LaunchAtLoginError.notBundled }

        let service = SMAppService.mainApp
        if enabled {
            switch service.status {
            case .enabled, .requiresApproval:
                return
            case .notRegistered, .notFound:
                try service.register()
            @unknown default:
                try service.register()
            }
        } else {
            guard service.status != .notRegistered else { return }
            try service.unregister()
        }
    }

    static func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}

enum LaunchAtLoginError: LocalizedError {
    case notBundled

    var errorDescription: String? {
        switch self {
        case .notBundled:
            return "开机启动需要以 Pulse.app 形式运行，请先运行 Install.command 或 Scripts/build-app.sh。"
        }
    }
}
