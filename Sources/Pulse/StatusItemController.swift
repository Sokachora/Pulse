import AppKit
import Combine
import SwiftUI

@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    private let store: MetricsStore
    private let settings: AppSettings
    private let statusItem: NSStatusItem
    private let popover = NSPopover()
    private let menu = NSMenu()
    private var cancellables: Set<AnyCancellable> = []
    private var popoverClosedAt = Date.distantPast
    private var isShowingContextMenu = false
    private var lastTitle = ""
    private var lastTooltip = ""
    private var lastChartKey = ""
    private var lastChartImage: NSImage?

    init(store: MetricsStore, settings: AppSettings) {
        self.store = store
        self.settings = settings
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        configure()
    }

    private func configure() {
        if let button = statusItem.button {
            button.image = MenuBarIcon.defaultImage()
            button.imagePosition = .imageLeading
            button.imageScaling = .scaleProportionallyDown
            button.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            button.target = self
            button.action = #selector(handleClick)
            // React on mouse-up: a transient popover closes on mouse-down when
            // the click lands outside it, which would make toggle-on-click
            // reopen instead of close.
            _ = button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "Pulse"
        }

        // Semitransient keeps the panel open while the user clicks the status
        // item again, so the same button can close it; it still dismisses when
        // interacting with another app.
        popover.behavior = .semitransient
        popover.animates = true
        popover.delegate = self
        popover.contentSize = NSSize(width: 344, height: 540)
        popover.contentViewController = NSHostingController(
            rootView: PopoverView(store: store, settings: settings)
        )

        Publishers.CombineLatest3(
            store.snapshotPublisher,
            settings.$menuBarMetric,
            settings.$menuBarChart
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _, _, _ in
            Task { @MainActor in
                self?.refreshStatusItem()
            }
        }
        .store(in: &cancellables)

        buildMenu()
        refreshStatusItem()

        // Development hook: PULSE_SHOW_POPOVER=1 PULSE_TAB=settings opens the
        // panel at launch for screenshots and layout checks.
        let environment = ProcessInfo.processInfo.environment
        if let rawTab = environment["PULSE_TAB"] {
            switch rawTab {
            case "settings":
                store.showsSettings = true
            case "sensors":
                store.selectedTab = .energy
            case "proxy":
                store.selectedTab = .network
                store.showsProxy = true
            default:
                if let tab = PopoverTab(rawValue: rawTab) {
                    store.selectedTab = tab
                }
            }
        }
        if environment["PULSE_SETTINGS"] == "1" {
            store.showsSettings = true
        }
        if environment["PULSE_PROXY"] == "1" {
            store.selectedTab = .network
            store.showsProxy = true
        }
        if environment["PULSE_SHOW_POPOVER"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                Task { @MainActor in self?.showPopover() }
            }
        }
        // Development hook: open the native context menu for a screenshot.
        if environment["PULSE_MENU"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                Task { @MainActor in self?.showContextMenu() }
            }
        }
        if let path = environment["PULSE_SNAPSHOT"] {
            // Long enough for the 1.5 s process sampler to produce CPU deltas;
            // PULSE_SNAPSHOT_DELAY gives charts time to fill for screenshots.
            let delay = Double(environment["PULSE_SNAPSHOT_DELAY"] ?? "") ?? 4.0
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0.5, delay)) { [weak self] in
                Task { @MainActor in self?.writeSnapshot(to: path) }
            }
        }
    }

    /// Renders the panel into a PNG for layout checks. Only reachable through
    /// the PULSE_SNAPSHOT development hook.
    private func writeSnapshot(to path: String) {
        guard let view = popover.contentViewController?.view,
              view.bounds.width > 0, view.bounds.height > 0,
              let representation = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { return }

        view.cacheDisplay(in: view.bounds, to: representation)
        guard let data = representation.representation(using: .png, properties: [:]) else { return }
        try? data.write(to: URL(fileURLWithPath: path))
    }

    private func refreshStatusItem() {
        guard let button = statusItem.button else { return }

        let snapshot = store.snapshot
        let cpuReady = store.cpuHistory.count > 1
        let hasSample = store.lastUpdated != nil
        let pendingRate = "\u{2007}\u{2007}\u{2007}\u{2007}--"
        var title = ""
        var chartValues: [Double]?
        var chartMax: Double?

        switch settings.menuBarMetric {
        case .iconOnly:
            break

        case .cpu:
            title = " " + (cpuReady ? Format.paddedPercent(snapshot.cpu.totalUsage) : Format.pendingPercent)
            chartValues = store.cpuHistory
            chartMax = 100

        case .memory:
            title = " " + (hasSample ? Format.paddedPercent(store.memoryPercent) : Format.pendingPercent)
            chartValues = store.memoryHistory
            chartMax = 100

        case .network:
            title = " " + (hasSample
                ? Format.paddedCompactRate(snapshot.network.downBytesPerSecond)
                : pendingRate) + "/s"
            chartValues = store.networkDownHistory

        case .cpuAndMemory:
            let percent = cpuReady ? Format.paddedPercent(snapshot.cpu.totalUsage) : Format.pendingPercent
            let memory = hasSample ? Format.paddedPercent(store.memoryPercent) : Format.pendingPercent
            title = " \(percent) · \(memory)"
            chartValues = store.cpuHistory
            chartMax = 100
        }

        var image = MenuBarIcon.defaultImage()
        if settings.menuBarChart, let values = chartValues, values.count > 1 {
            var hasher = Hasher()
            hasher.combine(settings.menuBarMetric.rawValue)
            hasher.combine(Int((chartMax ?? 0) * 10))
            for value in values {
                hasher.combine(Int((value * 10).rounded()))
            }
            let key = String(hasher.finalize())
            if key != lastChartKey || lastChartImage == nil {
                lastChartImage = MenuBarIcon.sparkline(values: values, fixedMax: chartMax)
                    ?? MenuBarIcon.defaultImage()
                lastChartKey = key
            }
            image = lastChartImage ?? MenuBarIcon.defaultImage()
        } else {
            lastChartImage = nil
            lastChartKey = ""
        }

        if title != lastTitle {
            button.title = title
            lastTitle = title
        }
        button.image = image

        let tip = tooltip(for: snapshot)
        if tip != lastTooltip {
            button.toolTip = tip
            lastTooltip = tip
        }
    }

    private func tooltip(for snapshot: MetricsSnapshot) -> String {
        var parts: [String] = [
            "CPU \(Format.percent(snapshot.cpu.totalUsage))",
            "内存 \(Format.percent(store.memoryPercent))",
            "↓\(Format.rate(snapshot.network.downBytesPerSecond)) ↑\(Format.rate(snapshot.network.upBytesPerSecond))",
        ]

        // Sensors are only sampled while the panel is open (or curve mode is
        // active); do not present an old temperature as if it were current.
        if store.isPopoverVisible || store.fanMode != .auto {
            if let temperature = snapshot.sensors.cpuTemperature {
                parts.append(Format.temperature(temperature))
            }
            if let fan = store.selectedFan {
                parts.append("风扇 \(Format.rpm(fan.actualRPM)) RPM")
            }
        }

        return "Pulse · " + parts.joined(separator: " · ")
    }

    @objc private func handleClick() {
        // While the native menu is tracking, the button action must not also
        // toggle the panel (it would open behind the menu).
        guard !isShowingContextMenu else { return }
        guard let event = NSApp.currentEvent else {
            togglePopover()
            return
        }

        let isRightClick = event.type == .rightMouseUp
            || event.modifierFlags.contains(.control)

        if isRightClick {
            showContextMenu()
        } else {
            togglePopover()
        }
    }

    /// Opens the context menu the way the system does for a status item:
    /// assigning `menu` to the status item and simulating a click gives AppKit
    /// its native placement, highlight and keyboard navigation.
    private func showContextMenu() {
        guard !isShowingContextMenu, let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        }
        isShowingContextMenu = true
        statusItem.menu = menu
        button.performClick(nil)
        statusItem.menu = nil
        isShowingContextMenu = false
    }

    private func togglePopover() {
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        // If this same click already dismissed the popover (transient behavior
        // closes on mouse-down), do not immediately reopen it.
        if Date().timeIntervalSince(popoverClosedAt) < 0.4 {
            return
        }
        showPopover()
    }

    private func showPopover() {
        guard let button = statusItem.button, button.window != nil else { return }
        // Do not activate the app just to show the panel: doing so stole
        // keyboard focus from whatever the user was typing in. Only the purge
        // authorization flow needs the app in front (MetricsStore does it).
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        // NSPopover silently no-ops if the positioning view is not visible;
        // never claim visible state (and 1 s sampling) in that case.
        store.setPopoverVisible(popover.isShown)

        // AppKit scrolls a scroll view to keep the first focusable control
        // visible, which clipped the first settings card by its top padding.
        // Clear the implicit first responder so the panel opens at true top.
        if popover.isShown {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.popover.contentViewController?.view.window?.makeFirstResponder(nil)
            }
        }
    }

    func popoverDidClose(_ notification: Notification) {
        popoverClosedAt = Date()
        store.setPopoverVisible(false)
    }

    private func buildMenu() {
        let open = NSMenuItem(title: "打开 Pulse", action: #selector(openFromMenu), keyEquivalent: "")
        open.target = self
        menu.addItem(open)

        let proxy = NSMenuItem(title: "代理设置…", action: #selector(openProxyFromMenu), keyEquivalent: "")
        proxy.target = self
        menu.addItem(proxy)

        let settingsItem = NSMenuItem(title: "设置…", action: #selector(openSettingsFromMenu), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "退出 Pulse", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    @objc private func openFromMenu() {
        showPopover()
    }

    @objc private func openProxyFromMenu() {
        store.selectedTab = .network
        store.showsProxy = true
        showPopover()
    }

    @objc private func openSettingsFromMenu() {
        store.showsSettings = true
        showPopover()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

}
