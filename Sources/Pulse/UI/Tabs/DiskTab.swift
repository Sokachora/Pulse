import SwiftUI

struct DiskTab: View {
    @ObservedObject var store: MetricsStore
    @ObservedObject var settings: AppSettings

    @State private var scale: Double = 1

    private var disk: DiskSnapshot { store.snapshot.disk }

    var body: some View {
        VStack(spacing: Space.m) {
            capacityCard
            throughputCard
            detailCard
            Card {
                InfoNote("当前只统计根卷容量与整机 IO；逐卷、逐分区明细尚未实现。")
            }
        }
        .onAppear { updateScale(peak, reset: true) }
        .onChange(of: peak) { _, newValue in
            updateScale(newValue)
        }
    }

    private var capacityCard: some View {
        Card {
            VStack(alignment: .leading, spacing: Space.s) {
                CardTitle("磁盘", trailing: "根卷")

                HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                    Text(Format.bytes(disk.free))
                        .font(Typo.metricLarge)
                        .lineLimit(1)
                    Text("可用")
                        .font(Typo.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: Space.s)
                    Text("共 \(Format.bytes(disk.total))")
                        .font(Typo.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }

                CapacityBar(fraction: usedFraction)

                HStack(spacing: Space.l) {
                    LegendDot(color: Theme.blue, text: "已用 \(Format.bytes(disk.used))")
                    LegendDot(color: Color.primary.opacity(0.18), text: "可用 \(Format.bytes(disk.free))")
                    Spacer()
                }
            }
        }
    }

    private var throughputCard: some View {
        Card {
            VStack(alignment: .leading, spacing: Space.s) {
                CardTitle("读写速率", trailing: "峰值 \(Format.rate(scale))")

                HStack(alignment: .firstTextBaseline, spacing: Space.l) {
                    metricColumn(
                        title: "读取",
                        value: Format.rate(disk.readBytesPerSecond),
                        color: Theme.blue
                    )
                    Spacer(minLength: Space.s)
                    metricColumn(
                        title: "写入",
                        value: Format.rate(disk.writeBytesPerSecond),
                        color: Theme.teal,
                        alignment: .trailing
                    )
                }

                ZStack {
                    Sparkline(
                        values: store.diskWriteHistory,
                        color: Theme.teal,
                        fixedMax: scale,
                        filled: false,
                        lineWidth: 1.3
                    )
                    Sparkline(
                        values: store.diskReadHistory,
                        color: Theme.blue,
                        fixedMax: scale,
                        filled: true,
                        lineWidth: 1.6
                    )
                }
                .frame(height: 48)

                HStack(spacing: Space.l) {
                    LegendDot(color: Theme.blue, text: "读取")
                    LegendDot(color: Theme.teal, text: "写入")
                    Spacer()
                }
            }
        }
    }

    private var detailCard: some View {
        Card {
            VStack(alignment: .leading, spacing: Space.s) {
                CardTitle("累计 IO")
                DetailRow("累计读取", Format.bytes(disk.totalRead))
                DetailRow("累计写入", Format.bytes(disk.totalWritten))
                DetailRow("采样间隔", "\(Int(store.currentInterval)) 秒")
            }
        }
    }

    private func metricColumn(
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

    private var usedFraction: Double {
        guard disk.total > 0 else { return 0 }
        return Double(disk.used) / Double(disk.total)
    }

    private var peak: Double {
        max(store.diskReadHistory.max() ?? 0, store.diskWriteHistory.max() ?? 0)
    }

    private func updateScale(_ peak: Double, reset: Bool = false) {
        let target = ChartScale.nice(max(peak * 1.15, 1))
        if reset || target > scale {
            scale = target
        } else if target < scale * 0.55 {
            scale = target
        }
    }
}