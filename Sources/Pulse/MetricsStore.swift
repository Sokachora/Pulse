import AppKit
import Combine
import Foundation

@MainActor
final class MetricsStore: ObservableObject {
    @Published private(set) var snapshot: MetricsSnapshot = .empty
    @Published private(set) var cpuHistory: [Double] = []
    @Published private(set) var memoryHistory: [Double] = []
    @Published private(set) var networkDownHistory: [Double] = []
    @Published private(set) var networkUpHistory: [Double] = []
    @Published private(set) var diskReadHistory: [Double] = []
    @Published private(set) var diskWriteHistory: [Double] = []
    @Published private(set) var history: [HistorySample] = []
    /// Bucketed samples for the overview trend chart (range from settings).
    @Published private(set) var trendSamples: [HistorySample] = []
    @Published private(set) var historyRecordCount = 0
    @Published private(set) var historyBytes: Int64 = 0
    @Published private(set) var historyStorageAvailable = false
    @Published private(set) var isExportingHistory = false
    @Published private(set) var lastUpdated: Date?
    @Published private(set) var isPopoverVisible = false
    @Published private(set) var isPurging = false
    @Published private(set) var purgeMessage: String?
    @Published private(set) var processMessage: String?
    @Published private(set) var pressureWarningSeconds: Int = 0

    @Published var selectedTab: PopoverTab = .overview {
        didSet {
            guard oldValue != selectedTab else { return }
            showsProxy = false
            refreshSamplingOptions()
            if selectedTab == .overview {
                refreshTrend(force: true)
            }
        }
    }

    /// Settings is a route inside the same panel, not a tab. Keeping it out of
    /// `PopoverTab` is what lets the six resource tabs fit at 344pt.
    @Published var showsSettings = false {
        didSet {
            guard oldValue != showsSettings else { return }
            if showsSettings {
                showsProxy = false
            }
            refreshSamplingOptions()
            if showsSettings {
                Task { @MainActor in await self.refreshHistoryStats() }
            }
        }
    }

    /// Secondary proxy page inside the Network tab. Same idea as settings:
    /// keep it out of the tab bar and give it a back header instead.
    @Published var showsProxy = false {
        didSet {
            guard oldValue != showsProxy else { return }
            if showsProxy {
                showsSettings = false
            }
        }
    }

    @Published private(set) var fanMode: FanMode = .auto
    @Published var manualFanRPM: Double = 2000
    @Published private(set) var helperConnected = false
    @Published private(set) var helperFans: [HelperFanStatus.Fan] = []
    @Published private(set) var fanMessage: String?

    let settings: AppSettings

    private let engine = SamplingEngine()
    private let fanClient = FanHelperClient()
    private let fanIOQueue = DispatchQueue(label: "com.sokach.pulse.fanio", qos: .utility)
    private let historyLimit = 60
    private let fullHistoryLimit = 3600
    private let pressureNotifyInterval: TimeInterval = 30 * 60
    private var historyStore: HistoryStore?
    private var trendGeneration = 0
    private var lastTrendRefresh = Date.distantPast

    private var heartbeatTimer: Timer?
    private var historyPruneTimer: Timer?
    private var manualFlushWorkItem: DispatchWorkItem?
    private var pendingManualRPM: Double?
    private var lastFanWrite = Date.distantPast
    private var lastCurveWrite = Date.distantPast
    private var lastCurveRefresh = Date.distantPast
    private var lastAppliedCurveRPM: Int?
    private var curveGovernor = FanCurveGovernor()
    private var pressureSince: Date?
    private var lastPressureNotification = Date.distantPast
    private var purgeClearItem: DispatchWorkItem?
    private var processClearItem: DispatchWorkItem?
    private var screenAsleep = false
    private var systemAsleep = false
    private var sessionLocked = false
    private var pausedForSleep = false
    private var lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
    private var workspaceObservers: [NSObjectProtocol] = []
    private var notificationObservers: [NSObjectProtocol] = []
    private var cancellables: Set<AnyCancellable> = []

    init(settings: AppSettings) {
        self.settings = settings
    }

    // MARK: - Lifecycle

    func start() {
        setUpHistoryStore()
        engine.start(interval: effectiveInterval, options: samplingOptions) { [weak self] sample in
            Task { @MainActor in
                self?.apply(sample)
            }
        }

        observeSettings()
        observeSystem()
    }

    func stop() {
        stopHeartbeat()
        stopHistoryPruneTimer()
        cancelPendingManualWrite()
        engine.stop()

        let workspace = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach { workspace.removeObserver($0) }
        workspaceObservers.removeAll()
        notificationObservers.forEach { NotificationCenter.default.removeObserver($0) }
        notificationObservers.removeAll()
        cancellables.removeAll()
    }

    func setPopoverVisible(_ visible: Bool) {
        guard isPopoverVisible != visible else { return }
        isPopoverVisible = visible
        // Always take one fresh sample on open. Previously this only happened
        // when the workload set was unchanged, so the first frame could show a
        // value up to `idleInterval` seconds old and then jump.
        engine.update(
            interval: effectiveInterval,
            options: samplingOptions,
            forceSample: visible
        )
        if visible {
            refreshTrend(force: true)
            Task { @MainActor in await self.refreshHistoryStats() }
        }
    }

    // MARK: - Memory

    func releaseMemory() {
        guard !isPurging else { return }
        // Bring the app forward so the administrator authorization dialog is
        // visible instead of appearing behind another window.
        NSApp.activate(ignoringOtherApps: true)
        isPurging = true
        purgeMessage = nil

        Task {
            let outcome = await MemoryReleaser.purge()
            self.isPurging = false
            self.purgeMessage = outcome.message
            self.schedulePurgeClear()
            self.engine.refreshNow()
        }
    }

    func terminate(_ process: TopProcess) {
        guard process.isTerminable else {
            setProcessMessage(
                process.uid == UInt32(getuid())
                    ? "不能结束 Pulse 自身。"
                    : "只能结束当前用户的进程。"
            )
            return
        }

        guard ProcessInspector.matches(process) else {
            setProcessMessage("进程已退出或 PID 已被复用，已取消结束操作。")
            return
        }

        errno = 0
        if kill(process.pid, SIGTERM) == 0 {
            setProcessMessage("已向 \(process.name)（PID \(process.pid)）发送结束信号。")
            engine.refreshNow()
        } else {
            setProcessMessage("结束失败：\(String(cString: strerror(errno)))")
        }
    }

    func clearProcessMessage() {
        processClearItem?.cancel()
        processClearItem = nil
        processMessage = nil
    }

    func clearPurgeMessage() {
        purgeClearItem?.cancel()
        purgeClearItem = nil
        purgeMessage = nil
    }

    private func setProcessMessage(_ message: String) {
        processMessage = message
        scheduleProcessClear()
    }

    private func schedulePurgeClear() {
        purgeClearItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.purgeMessage = nil }
        }
        purgeClearItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 7, execute: item)
    }

    private func scheduleProcessClear() {
        processClearItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.processMessage = nil }
        }
        processClearItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 7, execute: item)
    }

    // MARK: - History export

    func exportHistory() {
        guard let historyStore else {
            HistoryExporter.presentSavePanel(samples: history)
            return
        }
        guard !isExportingHistory else { return }
        isExportingHistory = true

        Task { @MainActor in
            let stored = await historyStore.allSamples()
            let samples = stored.isEmpty ? self.history : stored
            let csv = await Task.detached(priority: .utility) {
                HistoryExporter.csv(from: samples)
            }.value
            self.isExportingHistory = false
            HistoryExporter.presentSavePanel(csv: csv, sampleCount: samples.count)
        }
    }

    // MARK: - History storage

    func clearHistory() {
        history.removeAll()
        cpuHistory.removeAll()
        memoryHistory.removeAll()
        networkDownHistory.removeAll()
        networkUpHistory.removeAll()
        diskReadHistory.removeAll()
        diskWriteHistory.removeAll()
        trendSamples.removeAll()

        guard let historyStore else { return }
        Task { @MainActor in
            await historyStore.clear()
            await self.refreshHistoryStats()
        }
    }

    private func setUpHistoryStore() {
        stopHistoryPruneTimer()
        guard let store = HistoryStore.defaultStore() else {
            historyStorageAvailable = false
            return
        }
        historyStore = store
        historyStorageAvailable = true

        Task { @MainActor in
            await store.prune(
                olderThan: Date().addingTimeInterval(
                    -Double(self.settings.historyRetentionDays) * 86_400
                )
            )
            let restored = await store.recent(
                since: Date().addingTimeInterval(-Double(self.fullHistoryLimit)),
                limit: self.fullHistoryLimit
            )
            self.restoreHistory(restored)
            await self.refreshHistoryStats()
            self.refreshTrend(force: true)
        }

        startHistoryPruneTimer()
    }

    // Prune during a long-running session as well, not only at launch and on
    // a retention change, so the database stays near the retention window
    // instead of accumulating samples until the next launch.
    private func startHistoryPruneTimer() {
        guard historyPruneTimer == nil, historyStore != nil else { return }

        let timer = Timer(timeInterval: 600, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let store = self.historyStore else { return }
                await store.prune(
                    olderThan: Date().addingTimeInterval(
                        -Double(self.settings.historyRetentionDays) * 86_400
                    )
                )
                await self.refreshHistoryStats()
            }
        }
        timer.tolerance = 60
        RunLoop.main.add(timer, forMode: .common)
        historyPruneTimer = timer
    }

    private func stopHistoryPruneTimer() {
        historyPruneTimer?.invalidate()
        historyPruneTimer = nil
    }

    private func restoreHistory(_ samples: [HistorySample]) {
        guard !samples.isEmpty else { return }

        var merged = history
        var timestamps = Set(merged.map(\.timestamp))
        for sample in samples where !timestamps.contains(sample.timestamp) {
            merged.append(sample)
            timestamps.insert(sample.timestamp)
        }
        merged.sort { $0.timestamp < $1.timestamp }
        if merged.count > fullHistoryLimit {
            merged.removeFirst(merged.count - fullHistoryLimit)
        }
        history = merged

        let recent = Array(merged.suffix(historyLimit))
        cpuHistory = recent.map(\.cpuUsage)
        memoryHistory = recent.map { sample in
            sample.memoryTotal > 0
                ? Double(sample.memoryUsed) / Double(sample.memoryTotal) * 100
                : 0
        }
        networkDownHistory = recent.map(\.networkDown)
        networkUpHistory = recent.map(\.networkUp)
        diskReadHistory = recent.map(\.diskRead)
        diskWriteHistory = recent.map(\.diskWrite)
    }

    private func refreshHistoryStats() async {
        guard let historyStore else {
            historyRecordCount = 0
            historyBytes = 0
            return
        }
        historyRecordCount = await historyStore.count()
        historyBytes = historyStore.fileSize
    }

    /// Re-queries the bucketed series for the overview chart. Throttled to once
    /// every two seconds so live sampling does not hammer the database.
    private func refreshTrend(force: Bool = false) {
        guard let historyStore else {
            trendSamples = []
            return
        }
        let now = Date()
        guard force || now.timeIntervalSince(lastTrendRefresh) >= 2 else { return }
        lastTrendRefresh = now

        let range = settings.historyRange
        trendGeneration += 1
        let generation = trendGeneration

        Task { @MainActor in
            let samples = await historyStore.bucketed(range: range)
            guard generation == self.trendGeneration,
                  self.settings.historyRange == range else { return }
            self.trendSamples = samples
        }
    }

    // MARK: - Menu bar / derived state

    var relativeUpdateText: String {
        Format.relativeUpdate(lastUpdated)
    }

    var snapshotPublisher: AnyPublisher<MetricsSnapshot, Never> {
        $snapshot.eraseToAnyPublisher()
    }

    var memoryPercent: Double {
        let memory = snapshot.memory
        guard memory.total > 0 else { return 0 }
        return Double(memory.used) / Double(memory.total) * 100
    }

    var selectedFan: FanInfo? {
        let fans = snapshot.sensors.fans
        if !fans.isEmpty {
            let index = min(max(0, settings.selectedFanIndex), fans.count - 1)
            return fans[index]
        }

        if let fan = helperFans.first(where: { $0.index == settings.selectedFanIndex }) ?? helperFans.first {
            return FanInfo(
                index: fan.index,
                actualRPM: fan.rpm,
                minRPM: fan.minRPM,
                maxRPM: fan.maxRPM,
                targetRPM: nil,
                isManual: fan.isManual
            )
        }

        return nil
    }

    var fanRange: ClosedRange<Double> {
        guard let fan = selectedFan else { return 1000...6000 }
        let minimum = Double(max(0, fan.minRPM))
        let maximum = Double(max(fan.maxRPM, fan.minRPM + 1))
        let span = maximum - minimum
        let low = minimum + span * 0.05
        let high = maximum - span * 0.05
        return high > low ? low...high : minimum...maximum
    }

    var isFanRangeUsable: Bool {
        guard let fan = selectedFan else { return false }
        return fan.maxRPM > fan.minRPM && fan.maxRPM >= 500
    }

    private var fanIndex: Int {
        if let fan = selectedFan { return fan.index }
        return min(max(0, settings.selectedFanIndex), 7)
    }

    // MARK: - Fan control

    func refreshHelperStatus() {
        if let status = fanClient.status() {
            helperConnected = true
            helperFans = status.fans
            if let fan = status.fans.first(where: { $0.index == fanIndex }) ?? status.fans.first {
                fanMessage = "helper 已连接 · \(Format.rpm(fan.rpm)) RPM · \(fan.isManual ? "手动" : "自动")"
            } else {
                fanMessage = "helper 已连接 · SMC 未报告风扇"
            }
        } else {
            helperConnected = false
            helperFans = []
            fanMessage = "helper 未连接。请运行 Install.command，或查看 /var/log/com.sokach.pulse.helper.log。"
        }
    }

    func setFanMode(_ mode: FanMode) {
        switch mode {
        case .auto:
            let restored = fanClient.restoreAuto()
            fanMode = .auto
            stopHeartbeat()
            cancelPendingManualWrite()
            curveGovernor.reset()
            lastAppliedCurveRPM = nil
            refreshSamplingOptions()
            refreshHelperStatus()
            fanMessage = restored
                ? "已恢复系统自动控制。"
                : "已请求恢复自动，但 helper 未确认。请查看 /var/log/com.sokach.pulse.helper.log。"

        case .manual:
            guard verifyHelper() else { return }
            let clamped = min(max(manualFanRPM, fanRange.lowerBound), fanRange.upperBound)
            lastFanWrite = Date()
            switch fanClient.setRPM(fan: fanIndex, rpm: Int(clamped.rounded())) {
            case .success:
                manualFanRPM = clamped
                fanMode = .manual
                cancelPendingManualWrite()
                curveGovernor.reset()
                lastAppliedCurveRPM = nil
                refreshSamplingOptions()
                startHeartbeat()
                fanMessage = "手动模式：\(Format.rpm(Int(clamped.rounded()))) RPM。退出 App 会自动恢复。"

            case .rateLimited:
                manualFanRPM = clamped
                fanMode = .manual
                curveGovernor.reset()
                lastAppliedCurveRPM = nil
                pendingManualRPM = clamped
                scheduleManualFlush()
                refreshSamplingOptions()
                startHeartbeat()
                fanMessage = "手动模式已开启，写入排队中…"

            case .failure:
                failFan("设置手动转速失败")
            }

        case .curve:
            guard verifyHelper() else { return }
            fanMode = .curve
            curveGovernor.reset()
            lastAppliedCurveRPM = nil
            lastCurveRefresh = .distantPast
            lastCurveWrite = .distantPast
            refreshSamplingOptions()
            applyCurve(force: true)
            if fanMode == .curve {
                startHeartbeat()
            }
        }
    }

    func setManualRPM(_ value: Double) {
        let clamped = min(max(value, fanRange.lowerBound), fanRange.upperBound)
        manualFanRPM = clamped
        guard fanMode == .manual else { return }

        // At most one write per second. A trailing write makes sure the final
        // slider position is always sent even when the drag ends inside the
        // throttle window.
        guard Date().timeIntervalSince(lastFanWrite) >= 1.0 else {
            pendingManualRPM = clamped
            scheduleManualFlush()
            return
        }

        pendingManualRPM = nil
        writeManualRPM(clamped)
    }

    private func scheduleManualFlush() {
        manualFlushWorkItem?.cancel()

        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.flushManualRPM() }
        }
        manualFlushWorkItem = item

        let delay = max(0.1, 1.0 - Date().timeIntervalSince(lastFanWrite))
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func flushManualRPM() {
        guard fanMode == .manual, let rpm = pendingManualRPM else { return }
        pendingManualRPM = nil
        writeManualRPM(rpm)
    }

    private func writeManualRPM(_ rpm: Double) {
        lastFanWrite = Date()
        switch fanClient.setRPM(fan: fanIndex, rpm: Int(rpm.rounded())) {
        case .success:
            helperConnected = true
            fanMessage = "手动模式：\(Format.rpm(Int(rpm.rounded()))) RPM。"
        case .rateLimited:
            // The helper accepted the connection but its 1/s limiter asked us
            // to wait. Retry instead of treating it as a write failure.
            pendingManualRPM = rpm
            scheduleManualFlush()
            fanMessage = "写入排队中，稍后重试…"
        case .failure:
            failFan("写入风扇转速失败")
        }
    }

    func applyCurve(force: Bool = false) {
        guard fanMode == .curve else { return }
        let now = Date()
        let minimumGap: TimeInterval = force ? 1.0 : 1.5
        guard now.timeIntervalSince(lastCurveWrite) > minimumGap else { return }

        // If the temperature sensor is temporarily unavailable, bias toward
        // cooling rather than idling the fan at the lowest control point.
        let temperature = snapshot.sensors.cpuTemperature ?? 70
        let curve = FanCurve(points: settings.curvePoints)
        let target = curveGovernor.rpm(for: temperature, curve: curve, force: force)
        let refreshDue = now.timeIntervalSince(lastCurveRefresh) > 10

        // The governor keeps the same RPM within the hysteresis band; skip the
        // SMC write unless it is time to re-assert control after wake/restart.
        guard force || refreshDue || target != lastAppliedCurveRPM else { return }
        lastCurveWrite = now

        switch fanClient.setRPM(fan: fanIndex, rpm: target) {
        case .success:
            helperConnected = true
            lastAppliedCurveRPM = target
            lastCurveRefresh = now
            fanMessage = "曲线：\(Int(temperature.rounded()))°C → \(Format.rpm(target)) RPM"
        case .rateLimited:
            fanMessage = "曲线写入排队，稍后重试…"
        case .failure:
            failFan("曲线写入失败")
        }
    }

    private func verifyHelper() -> Bool {
        if fanClient.status() != nil {
            helperConnected = true
            return true
        }
        helperConnected = false
        fanMessage = "helper 未连接。请运行 Install.command，或查看 /var/log/com.sokach.pulse.helper.log。"
        return false
    }

    private func failFan(_ message: String) {
        let restored = fanClient.restoreAuto()
        fanMode = .auto
        stopHeartbeat()
        cancelPendingManualWrite()
        curveGovernor.reset()
        lastAppliedCurveRPM = nil
        helperConnected = restored
        fanMessage = restored
            ? "\(message)，已恢复自动。请检查 helper 日志。"
            : "\(message)，且恢复自动未确认。请查看 helper 日志。"
        refreshSamplingOptions()
    }

    private func cancelPendingManualWrite() {
        manualFlushWorkItem?.cancel()
        manualFlushWorkItem = nil
        pendingManualRPM = nil
    }

    private func startHeartbeat() {
        guard heartbeatTimer == nil else { return }

        // .common keeps the heartbeat firing while a menu, alert or slider
        // tracking loop is running; otherwise the 45 s watchdog can trip while
        // the user is simply holding a menu open.
        let timer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.sendHeartbeat()
            }
        }
        timer.tolerance = 2
        RunLoop.main.add(timer, forMode: .common)
        heartbeatTimer = timer
    }

    private func sendHeartbeat() {
        let client = fanClient
        fanIOQueue.async {
            client.heartbeat()
        }
    }

    private func stopHeartbeat() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
    }

    // MARK: - Sampling schedule

    private var isAsleep: Bool {
        screenAsleep || systemAsleep || sessionLocked
    }

    var currentInterval: TimeInterval {
        effectiveInterval
    }

    private var samplingOptions: SamplingOptions {
        let visible = isPopoverVisible && !showsSettings
        // SMC reads are the most expensive part of a sample. The energy page is
        // the only tab that shows temperatures/fans, so other tabs skip it.
        let showsSensors = visible && selectedTab == .energy
        let needsSensors = showsSensors || fanMode == .curve
        // CPU and memory pages both show a top-process list; settings does not.
        let needsProcesses = visible && (selectedTab == .cpu || selectedTab == .memory)
        return SamplingOptions(sensors: needsSensors, processes: needsProcesses)
    }

    private var effectiveInterval: TimeInterval {
        // The settings page is static and needs no SMC or 1 s refresh.
        if isPopoverVisible && showsSettings && fanMode == .auto {
            return max(settings.idleInterval, 2)
        }

        let base = isPopoverVisible ? settings.visibleInterval : settings.idleInterval
        guard lowPowerMode else { return base }
        return max(base, isPopoverVisible ? 2 : 15)
    }

    private func refreshSamplingOptions() {
        engine.update(interval: effectiveInterval, options: samplingOptions)
    }

    private func apply(_ sample: MetricsSnapshot) {
        snapshot = sample
        lastUpdated = sample.timestamp
        record(sample)
        if isPopoverVisible && selectedTab == .overview {
            refreshTrend()
        }
        evaluatePressure(sample.memory, at: sample.timestamp)

        // An in-flight sample can land after the sleep handler restored auto;
        // never re-assert manual control while the machine is going to sleep.
        guard !isAsleep else { return }

        if fanMode == .curve {
            applyCurve()
        } else if fanMode == .manual,
                  Date().timeIntervalSince(lastFanWrite) > 5 {
            // Re-apply after sleep/wake or a helper restart. The helper's
            // watchdog still protects the machine if this app disappears.
            setManualRPM(manualFanRPM)
        }
    }

    private func record(_ sample: MetricsSnapshot) {
        let memoryPercent = sample.memory.total > 0
            ? Double(sample.memory.used) / Double(sample.memory.total) * 100
            : 0

        append(sample.cpu.totalUsage, to: &cpuHistory)
        append(memoryPercent, to: &memoryHistory)
        append(sample.network.downBytesPerSecond, to: &networkDownHistory)
        append(sample.network.upBytesPerSecond, to: &networkUpHistory)
        append(sample.disk.readBytesPerSecond, to: &diskReadHistory)
        append(sample.disk.writeBytesPerSecond, to: &diskWriteHistory)

        let entry = HistorySample(
            timestamp: sample.timestamp,
            cpuUsage: sample.cpu.totalUsage,
            memoryUsed: sample.memory.used,
            memoryTotal: sample.memory.total,
            pressure: sample.memory.pressure,
            networkDown: sample.network.downBytesPerSecond,
            networkUp: sample.network.upBytesPerSecond,
            diskRead: sample.disk.readBytesPerSecond,
            diskWrite: sample.disk.writeBytesPerSecond,
            batteryPercent: sample.battery?.percentage
        )
        history.append(entry)
        historyStore?.insert(entry)
        // Trim in chunks so a 3600-element array is not shifted on every tick.
        if history.count > fullHistoryLimit + 120 {
            history.removeFirst(history.count - fullHistoryLimit)
        }
    }

    private func append(_ value: Double, to array: inout [Double]) {
        array.append(value)
        if array.count > historyLimit {
            array.removeFirst(array.count - historyLimit)
        }
    }

    private func evaluatePressure(_ memory: MemorySnapshot, at date: Date) {
        guard memory.pressure != .normal else {
            pressureSince = nil
            if pressureWarningSeconds != 0 {
                pressureWarningSeconds = 0
            }
            return
        }

        let since = pressureSince ?? date
        pressureSince = since
        pressureWarningSeconds = Int(date.timeIntervalSince(since))

        let threshold: TimeInterval = memory.pressure == .critical ? 60 : 300
        guard date.timeIntervalSince(since) >= threshold else { return }
        guard settings.notificationsEnabled else { return }
        guard date.timeIntervalSince(lastPressureNotification) >= pressureNotifyInterval else { return }

        lastPressureNotification = date
        UserNotifier.shared.notify(
            title: memory.pressure == .critical ? "内存压力严重" : "内存压力偏高",
            body: "已持续 \(max(1, pressureWarningSeconds / 60)) 分钟。"
                + "缓存 \(Format.bytes(memory.cached))，可考虑释放文件缓存或结束高占用 App。",
            identifier: "pulse.memory.pressure"
        )
    }

    // MARK: - Settings / system observers

    private func observeSettings() {
        settings.$visibleInterval
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.refreshSamplingOptions() }
            }
            .store(in: &cancellables)

        settings.$idleInterval
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.refreshSamplingOptions() }
            }
            .store(in: &cancellables)

        settings.$selectedFanIndex
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.fanMode != .auto else { return }
                    if self.fanMode == .manual {
                        self.setManualRPM(self.manualFanRPM)
                    } else {
                        self.curveGovernor.reset()
                        self.lastAppliedCurveRPM = nil
                        self.applyCurve(force: true)
                    }
                }
            }
            .store(in: &cancellables)

        settings.$curvePoints
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.fanMode == .curve else { return }
                    self.curveGovernor.reset()
                    self.lastAppliedCurveRPM = nil
                    self.applyCurve(force: true)
                }
            }
            .store(in: &cancellables)

        settings.$historyRange
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.refreshTrend(force: true) }
            }
            .store(in: &cancellables)

        settings.$historyRetentionDays
            .dropFirst()
            .sink { [weak self] days in
                Task { @MainActor in
                    guard let self, let store = self.historyStore else { return }
                    await store.prune(
                        olderThan: Date().addingTimeInterval(-Double(days) * 86_400)
                    )
                    await self.refreshHistoryStats()
                }
            }
            .store(in: &cancellables)
    }

    private func observeSystem() {
        let workspace = NSWorkspace.shared.notificationCenter

        let screenSleep = workspace.addObserver(
            forName: NSWorkspace.screensDidSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.setScreenAsleep(true) }
        }
        workspaceObservers.append(screenSleep)

        let screenWake = workspace.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.setScreenAsleep(false) }
        }
        workspaceObservers.append(screenWake)

        let systemSleep = workspace.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.setSystemAsleep(true) }
        }
        workspaceObservers.append(systemSleep)

        let systemWake = workspace.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.setSystemAsleep(false) }
        }
        workspaceObservers.append(systemWake)

        let sessionLock = workspace.addObserver(
            forName: NSWorkspace.sessionDidResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.setSessionLocked(true) }
        }
        workspaceObservers.append(sessionLock)

        let sessionUnlock = workspace.addObserver(
            forName: NSWorkspace.sessionDidBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.setSessionLocked(false) }
        }
        workspaceObservers.append(sessionUnlock)

        let powerObserver = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
                self.refreshSamplingOptions()
            }
        }
        notificationObservers.append(powerObserver)
    }

    private func setScreenAsleep(_ asleep: Bool) {
        guard screenAsleep != asleep else { return }
        screenAsleep = asleep
        updateSleepState()
    }

    private func setSystemAsleep(_ asleep: Bool) {
        guard systemAsleep != asleep else { return }
        systemAsleep = asleep
        updateSleepState()
    }

    private func setSessionLocked(_ locked: Bool) {
        guard sessionLocked != locked else { return }
        sessionLocked = locked
        updateSleepState()
    }

    private func updateSleepState() {
        let shouldPause = isAsleep
        guard pausedForSleep != shouldPause else { return }
        pausedForSleep = shouldPause
        engine.setPaused(shouldPause)

        guard !shouldPause else {
            stopHeartbeat()
            cancelPendingManualWrite()
            return
        }

        refreshSamplingOptions()

        guard fanMode != .auto else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            Task { @MainActor in
                guard let self, !self.isAsleep, self.fanMode != .auto else { return }
                if self.fanMode == .curve {
                    self.curveGovernor.reset()
                    self.lastAppliedCurveRPM = nil
                    self.applyCurve(force: true)
                } else {
                    self.setManualRPM(self.manualFanRPM)
                }
                // A failed write falls back to auto; do not leave a heartbeat
                // running in that state.
                if self.fanMode != .auto {
                    self.startHeartbeat()
                }
            }
        }
    }
}
