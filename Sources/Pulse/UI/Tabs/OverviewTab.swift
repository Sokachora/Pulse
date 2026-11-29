import SwiftUI

/// One-glance summary of the five resource pages. Each card is a shortcut to
/// its detail page; the page itself stays intentionally shallow.
struct OverviewTab: View {
    @ObservedObject var store: MetricsStore
    @ObservedObject var settings: AppSettings

    @State private var networkScale: Double = 1

    private var snapshot: MetricsSnapshot { store.snapshot }

    var body: some View {
        VStack(spacing: Space.m) {
            performanceCard
            networkCard
            diskCard
            if let battery = snapshot.battery {
                batteryCard(battery)
            } else {
                noBatteryCard
            }
        }
        .onAppear { updateNetworkScale(networkPeak, reset: true) }
        .onChange(of: networkPeak) { _, newValue in
            updateNetworkScale(newValue)
        }
    }

    // MARK: - Performance

    private var performanceCard: some View {
        Card {
            VStack(alignment: .leading, spacing: Space.s) {
                HStack(spacing: Space.s) {
                    Text("系统概览")
                        .font(Typo.cardTitle)
                    Spacer(minLength: Space.s)
                    RangePicker(selection: $settings.historyRange)
                }

                HStack(alignment: .top, spacing: Space.l) {
                    metricColumn(
                        title: "CPU",
                        value: Format.percent(snapshot.cpu.totalUsage),
                        color: Theme.blue
                    )
                    metricColumn(
                        title: "内存",
                        value: Format.percent(store.memoryPercent),
                        color: Theme.indigo,
                        trailing: true
                    )
                }

                ZStack {
                    if cpuSeries.count > 1 {
                        Sparkline(
                            values: cpuSeries,
                            color: Theme.blue,
                            fixedMax: 100,
                            timestamps: trendTimestamps,
                            timeWindow: trendTimestamps == nil ? nil : trendWindow
                        )
                        Sparkline(
                            values: memorySeries,
                            color: Theme.indigo,
                            fixedMax: 100,
                            filled: false,
                            lineWidth: 1.3,
                            timestamps: trendTimestamps,
                            timeWindow: trendTimestamps == nil ? nil : trendWindow
                        )
                    } else {
                        Text("历史曲线会在采样几次后出现")
                            .font(Typo.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(height: 44)

                HStack(spacing: Space.s) {
                    Text("\(snapshot.cpu.perCore.count) 核")
                    if let load = snapshot.cpu.loadAverage.first {
                        StatusDot()
                        Text("负载 \(String(format: "%.2f", load))")
                    }
                    Spacer(minLength: Space.s)
                    Text(trendCaption)
                        .foregroundStyle(.tertiary)
                }
                .font(Typo.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
        }
    }

    /// Persisted trend for the selected range; until the first query returns,
    /// fall back to the live 60-point buffers so the card is never blank.
    private var cpuSeries: [Double] {
        if store.trendSamples.count > 1 {
            return store.trendSamples.map(\.cpuUsage)
        }
        return store.cpuHistory
    }

    private var memorySeries: [Double] {
        if store.trendSamples.count > 1 {
            return store.trendSamples.map { sample in
                sample.memoryTotal > 0
                    ? Double(sample.memoryUsed) / Double(sample.memoryTotal) * 100
                    : 0
            }
        }
        return store.memoryHistory
    }

    private var trendTimestamps: [Date]? {
        store.trendSamples.count > 1 ? store.trendSamples.map(\.timestamp) : nil
    }

    private var trendWindow: ClosedRange<Date> {
        let now = Date()
        return settings.historyRange.startDate(now: now)...now
    }

    /// Says how the chart's time axis should be read: the full selected range
    /// once enough samples fill it, otherwise the span actually recorded.
    private var trendCaption: String {
        let range = settings.historyRange
        let expected = range.seconds
        guard let first = store.trendSamples.first,
              let last = store.trendSamples.last,
              expected > 0 else {
            return "最近 \(range.title)"
        }
        let span = max(0, last.timestamp.timeIntervalSince(first.timestamp))
        if store.trendSamples.count > 1, span < expected * 0.8 {
            return "已记录 \(Format.durationShort(span))"
        }
        return "最近 \(range.title)"
    }

    private func metricColumn(
        title: String,
        value: String,
        color: Color,
        trailing: Bool = false
    ) -> some View {
        VStack(alignment: trailing ? .trailing : .leading, spacing: 2) {
            HStack(spacing: 4) {
                if trailing { Spacer(minLength: 0) }
                Circle()
                    .fill(color)
                    .frame(width: 5, height: 5)
                Text(title)
                    .font(Typo.caption)
                    .foregroundStyle(.secondary)
                if !trailing { Spacer(minLength: 0) }
            }
            Text(value)
                .font(Typo.metricHero)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: trailing ? .trailing : .leading)
    }

    // MARK: - Network

    private var networkCard: some View {
        tabCard(.network, help: "打开网络页") {
            VStack(alignment: .leading, spacing: Space.s) {
                overviewTitle(
                    "网络",
                    detail: networkDetail,
                    tag: snapshot.network.isVPN ? "VPN" : nil
                )

                HStack(alignment: .firstTextBaseline, spacing: Space.l) {
                    labeledMetric(
                        title: "下载",
                        value: Format.rate(snapshot.network.downBytesPerSecond),
                        color: Theme.blue
                    )
                    Spacer(minLength: Space.s)
                    labeledMetric(
                        title: "上传",
                        value: Format.rate(snapshot.network.upBytesPerSecond),
                        color: Theme.teal,
                        alignment: .trailing
                    )
                }

                // The proxy line shares the chart's 44 pt slot, so enabling a
                // proxy never pushes the battery card below the first screen.
                VStack(alignment: .leading, spacing: Space.xxs) {
                    if let proxy = snapshot.network.proxy {
                        Text("代理 \(proxy.displayText)")
                            .font(Typo.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    NetworkChart(
                        down: store.networkDownHistory,
                        up: store.networkUpHistory,
                        scale: networkScale
                    )
                }
                .frame(height: 44, alignment: .bottom)
            }
        }
    }

    /// Interface type plus its IPv4, e.g. `Wi‑Fi (en1) · 192.168.1.7`.
    private var networkDetail: String {
        let name = Format.interfaceName(snapshot.network.primaryInterface)
        guard let ip = snapshot.network.ipv4Address else { return name }
        return "\(name) · \(ip)"
    }

    private var networkPeak: Double {
        max(store.networkDownHistory.max() ?? 0, store.networkUpHistory.max() ?? 0)
    }

    private func updateNetworkScale(_ peak: Double, reset: Bool = false) {
        let target = ChartScale.nice(max(peak * 1.15, 1))
        if reset || target > networkScale {
            networkScale = target
        } else if target < networkScale * 0.55 {
            networkScale = target
        }
    }

    // MARK: - Disk

    private var diskCard: some View {
        tabCard(.disk, help: "打开磁盘页") {
            VStack(alignment: .leading, spacing: Space.s) {
                overviewTitle("磁盘", detail: "根卷")

                HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                    Text(Format.bytes(snapshot.disk.free))
                        .font(Typo.metricSmall)
                        .lineLimit(1)
                    Text("可用")
                        .font(Typo.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: Space.s)
                    Text("共 \(Format.bytes(snapshot.disk.total))")
                        .font(Typo.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }

                CapacityBar(fraction: diskUsedFraction)
            }
        }
    }

    private var diskUsedFraction: Double {
        let total = Double(snapshot.disk.total)
        guard total > 0 else { return 0 }
        return min(1, max(0, Double(snapshot.disk.used) / total))
    }

    // MARK: - Battery

    private func batteryCard(_ battery: BatterySnapshot) -> some View {
        tabCard(.energy, help: "打开能耗页") {
            VStack(alignment: .leading, spacing: Space.s) {
                overviewTitle("电池", detail: batteryState(battery))

                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    Text("\(battery.percentage)%")
                        .font(Typo.metricSmall)
                        .foregroundStyle(batteryColor(battery))

                    Text(batteryTime(battery))
                        .font(Typo.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Spacer(minLength: Space.s)

                    if let health = battery.healthPercent {
                        Text("健康 \(health)%")
                            .foregroundStyle(health < 80 ? Theme.orange : .secondary)
                    }
                    if let cycles = battery.cycleCount {
                        Text("循环 \(cycles)")
                            .foregroundStyle(.tertiary)
                    }
                    if let power = battery.powerText {
                        Text(power)
                            .foregroundStyle(.secondary)
                    }
                }
                .font(Typo.caption)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            }
        }
    }

    private var noBatteryCard: some View {
        tabCard(.energy, help: "打开能耗页") {
            VStack(alignment: .leading, spacing: Space.s) {
                overviewTitle("电池", detail: "未检测到")
                Text("台式机或当前电源不提供电池信息；功耗读数需要电池硬件支持。")
                    .font(Typo.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func batteryState(_ battery: BatterySnapshot) -> String {
        if battery.isCharging { return "充电中" }
        if battery.isPluggedIn { return "已接电源" }
        return "电池供电"
    }

    private func batteryTime(_ battery: BatterySnapshot) -> String {
        if battery.isCharging {
            return "充满 \(Format.batteryTime(battery.timeRemainingMinutes))"
        }
        return "剩余 \(Format.batteryTime(battery.timeRemainingMinutes))"
    }

    private func batteryColor(_ battery: BatterySnapshot) -> Color {
        if battery.percentage <= 10 && !battery.isPluggedIn { return Theme.red }
        if battery.percentage <= 25 && !battery.isPluggedIn { return Theme.orange }
        return Theme.green
    }

    // MARK: - Shared

    private func tabCard<Content: View>(
        _ tab: PopoverTab,
        help: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        Button {
            store.selectedTab = tab
        } label: {
            Card {
                content()
            }
        }
        .buttonStyle(PressableButtonStyle())
        .help(help)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private func overviewTitle(
        _ title: String,
        detail: String?,
        tag: String? = nil
    ) -> some View {
        HStack(spacing: Space.xs) {
            Text(title)
                .font(Typo.cardTitle)
            Image(systemName: "chevron.right")
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(.quaternary)
            if let tag {
                TagPill(text: tag)
            }
            Spacer(minLength: Space.s)
            if let detail {
                Text(detail)
                    .font(Typo.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
        }
    }

    private func labeledMetric(
        title: String,
        value: String,
        color: Color,
        alignment: HorizontalAlignment = .leading
    ) -> some View {
        VStack(alignment: alignment, spacing: 1) {
            Text(title)
                .font(Typo.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(Typo.metricSmall)
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }
}
