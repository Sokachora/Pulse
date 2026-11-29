import SwiftUI

struct CPUTab: View {
    @ObservedObject var store: MetricsStore
    @ObservedObject var settings: AppSettings
    let onTerminate: (TopProcess) -> Void

    private var cpu: CPUSnapshot { store.snapshot.cpu }

    var body: some View {
        VStack(spacing: Space.m) {
            heroCard
            loadCard
            ProcessListView(
                processes: store.snapshot.processes,
                hasSample: store.snapshot.hasProcessSample,
                message: store.processMessage,
                sort: $settings.processSort,
                title: "进程排行",
                onTerminate: onTerminate
            )
        }
    }

    private var heroCard: some View {
        Card {
            VStack(alignment: .leading, spacing: Space.s) {
                HStack(alignment: .top, spacing: Space.l) {
                    VStack(alignment: .leading, spacing: 2) {
                        CardTitle("处理器", trailing: coreCountText)
                        Text(Format.percent(cpu.totalUsage))
                            .font(Typo.metricLarge)
                            .lineLimit(1)
                        Text(summaryText)
                            .font(Typo.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: Space.s)

                    Sparkline(values: store.cpuHistory, fixedMax: 100)
                        .frame(width: 116, height: 48)
                }

                CoreGrid(values: cpu.perCore, performanceCores: cpu.performanceCores)
            }
        }
    }

    private var loadCard: some View {
        Card {
            VStack(alignment: .leading, spacing: Space.s) {
                CardTitle("负载与时间")
                DetailRow("1 分钟负载", String(format: "%.2f", cpu.loadAverage.first ?? 0))
                DetailRow("5 分钟负载", String(format: "%.2f", cpu.loadAverage.count > 1 ? cpu.loadAverage[1] : 0))
                DetailRow("15 分钟负载", String(format: "%.2f", cpu.loadAverage.count > 2 ? cpu.loadAverage[2] : 0))

                Divider().opacity(0.6)

                DetailRow("用户", Format.percent(cpu.user))
                DetailRow("系统", Format.percent(cpu.system))
                DetailRow("空闲", Format.percent(cpu.idle))
            }
        }
    }

    private var coreCountText: String {
        "\(max(cpu.perCore.count, SystemInfo.logicalCPUCount)) 核"
    }

    private var summaryText: String {
        if cpu.performanceCores > 0 || cpu.efficiencyCores > 0 {
            return "P 核 \(cpu.performanceCores) · E 核 \(cpu.efficiencyCores)"
        }
        return "负载 \(String(format: "%.2f", cpu.loadAverage.first ?? 0))"
    }
}