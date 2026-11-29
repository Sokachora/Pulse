import SwiftUI

// MARK: - Layout primitives

struct Card<Content: View>: View {
    var padding: CGFloat
    let content: Content

    init(padding: CGFloat = Space.l, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(padding)
            .background(
                Theme.card,
                in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                    .strokeBorder(Theme.stroke, lineWidth: 1)
            )
    }
}

struct CardTitle: View {
    let text: String
    var trailing: String?

    init(_ text: String, trailing: String? = nil) {
        self.text = text
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: Space.s) {
            Text(text)
                .font(Typo.cardTitle)
            Spacer(minLength: Space.s)
            if let trailing {
                Text(trailing)
                    .font(Typo.caption)
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

struct DetailRow: View {
    let label: String
    let value: String
    var tint: Color?

    init(_ label: String, _ value: String, tint: Color? = nil) {
        self.label = label
        self.value = value
        self.tint = tint
    }

    var body: some View {
        HStack(spacing: Space.m) {
            Text(label)
                .font(Typo.label)
                .foregroundStyle(.secondary)
            Spacer(minLength: Space.m)
            Text(value)
                .font(Typo.labelMedium)
                .monospacedDigit()
                .foregroundStyle(tint ?? .primary)
                .lineLimit(1)
                .minimumScaleFactor(0.9)
        }
        .frame(minHeight: 18)
    }
}

struct InfoNote: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(Typo.caption)
            .foregroundStyle(.tertiary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct LoadingCard: View {
    var body: some View {
        Card {
            HStack(spacing: Space.m) {
                ProgressView()
                    .controlSize(.small)
                Text("正在采样…")
                    .font(Typo.label)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .frame(height: 28)
        }
    }
}

// MARK: - Pills and legends

struct PressurePill: View {
    let pressure: MemoryPressure

    var body: some View {
        Text(pressure.label)
            .font(Typo.captionMedium)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .foregroundStyle(Theme.pressureColor(pressure))
            .background(Theme.pressureColor(pressure).opacity(0.14), in: Capsule())
    }
}

struct LegendDot: View {
    let color: Color
    let text: String

    var body: some View {
        HStack(spacing: Space.xs) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(text)
                .font(Typo.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.9)
        }
    }
}

struct StatusDot: View {
    var body: some View {
        Text("·")
            .font(Typo.caption)
            .foregroundStyle(.tertiary)
    }
}

/// Compact capsule label for connection state (VPN, proxy, …).
struct TagPill: View {
    let text: String
    var color: Color = Theme.teal

    var body: some View {
        Text(text)
            .font(Typo.captionMedium)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: Capsule())
    }
}

// MARK: - Charts

struct Sparkline: View {
    let values: [Double]
    var color: Color = Theme.blue
    var fixedMax: Double?
    var filled: Bool = true
    var lineWidth: CGFloat = 1.6
    /// When supplied with `timeWindow`, points are placed by timestamp instead
    /// of index. A 1-hour window with two minutes of data then draws a short
    /// segment at the right edge instead of stretching it across the card.
    var timestamps: [Date]?
    var timeWindow: ClosedRange<Date>?

    var body: some View {
        Canvas { context, size in
            guard values.count > 1, size.width > 1, size.height > 1 else { return }

            let maximum = max(fixedMax ?? (values.max() ?? 1), 0.0001)
            let stepX = size.width / CGFloat(values.count - 1)
            let useTime = timestamps?.count == values.count && timeWindow != nil
            let duration = useTime
                ? timeWindow!.upperBound.timeIntervalSince(timeWindow!.lowerBound)
                : 0

            var points: [CGPoint] = []
            points.reserveCapacity(values.count)
            for (index, value) in values.enumerated() {
                let normalized = min(1, max(0, value / maximum))
                let x: CGFloat
                if useTime, duration > 0, let timestamp = timestamps?[index] {
                    let fraction = timestamp.timeIntervalSince(timeWindow!.lowerBound) / duration
                    x = CGFloat(min(1, max(0, fraction))) * size.width
                } else {
                    x = CGFloat(index) * stepX
                }
                let y = size.height - 1 - CGFloat(normalized) * (size.height - 2)
                points.append(CGPoint(x: x, y: y))
            }

            let line = Self.smoothPath(points)

            if filled, let first = points.first, let last = points.last {
                var area = line
                area.addLine(to: CGPoint(x: last.x, y: size.height))
                area.addLine(to: CGPoint(x: first.x, y: size.height))
                area.closeSubpath()
                context.fill(
                    area,
                    with: .linearGradient(
                        Gradient(colors: [color.opacity(0.22), color.opacity(0.01)]),
                        startPoint: CGPoint(x: 0, y: 0),
                        endPoint: CGPoint(x: 0, y: size.height)
                    )
                )
            }

            context.stroke(
                line,
                with: .color(color),
                style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
            )
        }
    }

    /// Quadratic smoothing through segment midpoints. Cheap and stable, and it
    /// removes the jagged look the old straight-line path had at 1 s cadence.
    private static func smoothPath(_ points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        guard points.count > 2 else {
            if points.count == 2 { path.addLine(to: points[1]) }
            return path
        }

        for index in 1..<points.count {
            let previous = points[index - 1]
            let current = points[index]
            let midpoint = CGPoint(
                x: (previous.x + current.x) / 2,
                y: (previous.y + current.y) / 2
            )
            path.addQuadCurve(to: midpoint, control: previous)
        }
        path.addLine(to: points[points.count - 1])
        return path
    }
}

struct NetworkChart: View {
    let down: [Double]
    let up: [Double]
    let scale: Double

    var body: some View {
        ZStack {
            Sparkline(
                values: up,
                color: Theme.teal,
                fixedMax: scale,
                filled: false,
                lineWidth: 1.3
            )
            Sparkline(
                values: down,
                color: Theme.blue,
                fixedMax: scale,
                filled: true,
                lineWidth: 1.6
            )
        }
    }
}

/// Rounds a chart maximum up to a friendly 1/2/5 × 10ⁿ step so the y-axis does
/// not change on every sample.
enum ChartScale {
    static func nice(_ value: Double) -> Double {
        guard value.isFinite, value > 0 else { return 1 }
        let exponent = floor(log10(value))
        let base = pow(10, exponent)
        let fraction = value / base
        let step: Double
        if fraction <= 1 { step = 1 }
        else if fraction <= 2 { step = 2 }
        else if fraction <= 5 { step = 5 }
        else { step = 10 }
        return step * base
    }
}

struct CoreBar: View {
    let value: Double
    let color: Color
    var height: CGFloat = 16

    var body: some View {
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(Theme.track)
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(color)
                .frame(height: max(2, height * min(1, max(0, value / 100))))
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
    }
}

struct CoreGrid: View {
    let values: [Double]
    var performanceCores: Int = 0

    private var rows: [[(index: Int, value: Double)]] {
        guard !values.isEmpty else { return [] }
        let perRow = values.count > 12 ? Int(ceil(Double(values.count) / 2)) : values.count
        var result: [[(Int, Double)]] = []
        var index = 0
        while index < values.count {
            let end = min(index + perRow, values.count)
            result.append((index..<end).map { ($0, values[$0]) })
            index = end
        }
        return result
    }

    var body: some View {
        VStack(spacing: Space.xs) {
            if rows.isEmpty {
                Text("等待采样")
                    .font(Typo.caption)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, minHeight: 16, alignment: .leading)
            }
            ForEach(rows.indices, id: \.self) { rowIndex in
                HStack(spacing: 3) {
                    ForEach(rows[rowIndex], id: \.index) { core in
                        CoreBar(value: core.value, color: color(for: core.value, index: core.index))
                    }
                }
            }
        }
    }

    private func color(for value: Double, index: Int) -> Color {
        if value >= 70 { return Theme.orange }
        if performanceCores > 0 && index >= performanceCores { return Theme.teal }
        return Theme.blue
    }
}

struct MemoryBar: View {
    let memory: MemorySnapshot

    var body: some View {
        GeometryReader { geometry in
            let parts = segments
            let gap = CGFloat(max(0, parts.count - 1))
            HStack(spacing: 1) {
                ForEach(parts.indices, id: \.self) { index in
                    let part = parts[index]
                    Rectangle()
                        .fill(part.color)
                        .frame(width: max(0, (geometry.size.width - gap) * part.fraction))
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: 8)
        .background(Theme.track, in: Capsule())
    }

    private var segments: [(fraction: CGFloat, color: Color)] {
        let total = Double(max(memory.total, 1))
        let raw: [(Double, Color)] = [
            (Double(memory.app) / total, Theme.blue),
            (Double(memory.wired) / total, Theme.indigo),
            (Double(memory.compressed) / total, Theme.orange),
            (Double(memory.cached) / total, Theme.teal),
            (max(0, 1 - Double(memory.app + memory.wired + memory.compressed + memory.cached) / total),
             Color.primary.opacity(0.12))
        ]
        let sum = max(raw.reduce(0.0) { $0 + $1.0 }, 0.0001)
        return raw.map { (CGFloat($0.0 / sum), $0.1) }
    }
}

struct CapacityBar: View {
    let fraction: Double
    var color: Color = Theme.blue

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.track)
                Capsule()
                    .fill(color)
                    .frame(width: max(0, geometry.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: 8)
    }
}

struct FanDial: View {
    let fraction: Double
    let color: Color

    var body: some View {
        ZStack {
            Circle()
                .stroke(Theme.track, lineWidth: 3.5)
            Circle()
                .trim(from: 0, to: max(0.02, min(1, fraction)))
                .stroke(color, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 38, height: 38)
    }
}

// MARK: - Banners and toasts

struct PressureBanner: View {
    let pressure: MemoryPressure
    let seconds: Int
    var action: (() -> Void)?

    var body: some View {
        HStack(spacing: Space.m) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(Theme.pressureColor(pressure))

            VStack(alignment: .leading, spacing: 1) {
                Text(pressure == .critical ? "内存压力严重" : "内存压力偏高")
                    .font(Typo.labelMedium)
                Text(seconds >= 60 ? "已持续 \(seconds / 60) 分钟" : "刚刚开始")
                    .font(Typo.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: Space.s)

            if let action {
                Button("查看", action: action)
                    .buttonStyle(.plain)
                    .font(Typo.captionMedium)
                    .foregroundStyle(Theme.blue)
            }
        }
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.m)
        .background(
            Theme.pressureColor(pressure).opacity(0.10),
            in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                .strokeBorder(Theme.pressureColor(pressure).opacity(0.25), lineWidth: 1)
        )
    }
}

struct ToastView: View {
    let text: String
    let onClose: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: Space.m) {
            Image(systemName: "info.circle")
                .font(.system(size: 11))
                .foregroundStyle(Theme.blue)
                .padding(.top, 1)

            Text(text)
                .font(Typo.caption)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .frame(width: 16, height: 16)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.m)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                .strokeBorder(Theme.stroke, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
    }
}

// MARK: - Buttons

struct PressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.78 : 1)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct PrimaryActionButton: View {
    let title: String
    var hint: String?
    var busy: Bool = false
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.m) {
                if busy {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                }
                Text(title)
                Spacer(minLength: Space.s)
                if let hint {
                    Text(hint)
                        .font(Typo.caption)
                        .opacity(0.85)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
            .font(Typo.bodyMedium)
            .foregroundStyle(.white)
            .padding(.horizontal, Space.l)
            .frame(maxWidth: .infinity)
            .frame(height: 36)
            .background(
                Theme.blue.opacity(busy || disabled ? 0.6 : 1),
                in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
            )
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(busy || disabled)
    }
}

// MARK: - Memory detail

struct MemoryDetailCard: View {
    let memory: MemorySnapshot

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: Space.s) {
                CardTitle("内存明细", trailing: memory.pressure.label)

                DetailRow("已用", Format.memoryPair(used: memory.used, total: memory.total))
                DetailRow("App", Format.bytes(memory.app))
                DetailRow("有线", Format.bytes(memory.wired))
                DetailRow("压缩", Format.bytes(memory.compressed))
                DetailRow("缓存文件", Format.bytes(memory.cached))
                DetailRow("空闲", Format.bytes(memory.free))

                Divider().opacity(0.6)

                DetailRow(
                    "Swap",
                    "\(Format.bytes(memory.swapUsed)) / \(Format.bytes(memory.swapTotal))"
                )

                InfoNote("purge 只清理文件缓存，不会结束 App；缓存会在后续读写中重新建立。")
            }
        }
    }
}

// MARK: - Processes

struct ProcessListView: View {
    let processes: [TopProcess]
    let hasSample: Bool
    let message: String?
    @Binding var sort: ProcessSort
    var title: String = "占用最高"
    let onTerminate: (TopProcess) -> Void

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: Space.s) {
                HStack(spacing: Space.m) {
                    Text(title)
                        .font(Typo.cardTitle)

                    Spacer(minLength: Space.s)

                    Picker("", selection: $sort) {
                        ForEach(ProcessSort.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 104)
                }

                if !hasSample {
                    emptyRow("正在读取进程…")
                } else if processes.isEmpty {
                    emptyRow("暂无可读进程；其他用户的进程可能因为权限不可见。")
                } else {
                    HStack(spacing: Space.s) {
                        Text("进程")
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text("CPU")
                            .frame(width: 34, alignment: .trailing)
                        Text("内存")
                            .frame(width: 58, alignment: .trailing)
                        Color.clear
                            .frame(width: 34)
                    }
                    .font(Typo.caption)
                    .foregroundStyle(.tertiary)

                    ForEach(visibleProcesses) { process in
                        HStack(spacing: Space.s) {
                            Text(process.name)
                                .font(Typo.label)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            Text(String(format: "%.0f%%", process.cpuPercent))
                                .font(Typo.captionMedium)
                                .monospacedDigit()
                                .foregroundStyle(process.cpuPercent >= 25 ? Theme.orange : .secondary)
                                .frame(width: 34, alignment: .trailing)

                            Text(Format.bytes(process.footprint))
                                .font(Typo.label)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(width: 58, alignment: .trailing)

                            Group {
                                if process.isTerminable {
                                    Button("结束") {
                                        onTerminate(process)
                                    }
                                    .buttonStyle(.plain)
                                    .font(Typo.captionMedium)
                                    .foregroundStyle(Theme.orange)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Theme.orange.opacity(0.12), in: Capsule())
                                } else {
                                    Color.clear
                                }
                            }
                            .frame(width: 34, alignment: .trailing)
                        }
                        .frame(minHeight: 18)
                    }
                }

                InfoNote("按\(sort.title)排序 · CPU% 为两次采样差值 · 只能结束当前用户自己的进程。")
            }
        }
    }

    private func emptyRow(_ text: String) -> some View {
        Text(text)
            .font(Typo.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: 30, alignment: .leading)
    }

    private var visibleProcesses: [TopProcess] {
        let sorted = processes.sorted { left, right in
            switch sort {
            case .memory: return left.footprint > right.footprint
            case .cpu: return left.cpuPercent > right.cpuPercent
            }
        }
        return Array(sorted.prefix(7))
    }
}

// MARK: - Footer

struct StatusStrip: View {
    let snapshot: MetricsSnapshot
    let memoryPercent: Double
    let updated: Date?
    let interval: TimeInterval
    let isSampling: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(spacing: 5) {
                Text("CPU \(Format.percent(snapshot.cpu.totalUsage))")
                StatusDot()
                Text("内存 \(Format.percent(memoryPercent))")
                StatusDot()
                Text("↓ \(Format.compactRate(snapshot.network.downBytesPerSecond))/s")

                if let battery = snapshot.battery {
                    StatusDot()
                    Text("电池 \(battery.percentage)%")
                }

                Spacer(minLength: Space.xs)

                Text(Format.relativeUpdate(updated, now: context.date))
                    .foregroundStyle(.tertiary)
            }
            .font(Typo.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.9)
            .help(isSampling ? "每 \(Int(interval)) 秒采样" : "采样已暂停")
        }
    }
}

// MARK: - History range

struct RangePicker: View {
    @Binding var selection: HistoryRange

    var body: some View {
        HStack(spacing: 2) {
            ForEach(HistoryRange.allCases) { range in
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        selection = range
                    }
                } label: {
                    Text(range.title)
                        .font(.system(
                            size: 9.5,
                            weight: selection == range ? .semibold : .regular
                        ))
                        .foregroundStyle(selection == range ? Color.primary : Color.secondary)
                        .padding(.horizontal, 5)
                        .frame(height: 20)
                        .background {
                            if selection == range {
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(Theme.selection)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("最近 \(range.title)")
                .accessibilityAddTraits(selection == range ? .isSelected : [])
            }
        }
        .padding(2)
        .background(
            Color.primary.opacity(0.05),
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
    }
}

// MARK: - Tab bar

struct PopoverTabBar: View {
    @Binding var selection: PopoverTab
    let onSettings: () -> Void
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 2) {
            ForEach(PopoverTab.allCases) { tab in
                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        selection = tab
                    }
                } label: {
                    Text(tab.title)
                        .font(.system(
                            size: 11.5,
                            weight: selection == tab ? .semibold : .regular
                        ))
                        .foregroundStyle(selection == tab ? Color.primary : Color.secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 30)
                        .background {
                            if selection == tab {
                                RoundedRectangle(cornerRadius: Radius.pill, style: .continuous)
                                    .fill(Theme.selection)
                                    .matchedGeometryEffect(id: "selected-tab", in: namespace)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(selection == tab ? .isSelected : [])
            }

            Button(action: onSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("设置")
            .accessibilityLabel("设置")
        }
        .padding(3)
        .background(
            Color.primary.opacity(0.05),
            in: RoundedRectangle(cornerRadius: Radius.control + 1, style: .continuous)
        )
    }
}