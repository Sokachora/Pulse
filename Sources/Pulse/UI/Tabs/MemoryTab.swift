import SwiftUI

struct MemoryTab: View {
    @ObservedObject var store: MetricsStore
    @ObservedObject var settings: AppSettings
    let onTerminate: (TopProcess) -> Void

    private var memory: MemorySnapshot { store.snapshot.memory }

    var body: some View {
        VStack(spacing: Space.m) {
            heroCard
            MemoryDetailCard(memory: memory)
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
                HStack {
                    Text("内存")
                        .font(Typo.cardTitle)
                    Spacer()
                    PressurePill(pressure: memory.pressure)
                }

                HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                    Text(Format.bytes(memory.used))
                        .font(Typo.metricLarge)
                        .lineLimit(1)
                    Text("/ \(Format.bytes(memory.total))")
                        .font(Typo.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                MemoryBar(memory: memory)

                LazyVGrid(
                    columns: [GridItem(.flexible(), alignment: .leading),
                              GridItem(.flexible(), alignment: .leading)],
                    alignment: .leading,
                    spacing: Space.xs
                ) {
                    LegendDot(color: Theme.blue, text: "App \(Format.bytes(memory.app))")
                    LegendDot(color: Theme.indigo, text: "有线 \(Format.bytes(memory.wired))")
                    LegendDot(color: Theme.orange, text: "压缩 \(Format.bytes(memory.compressed))")
                    LegendDot(color: Theme.teal, text: "缓存 \(Format.bytes(memory.cached))")
                }
            }
        }
    }
}