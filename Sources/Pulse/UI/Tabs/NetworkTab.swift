import SwiftUI

struct NetworkTab: View {
    @ObservedObject var store: MetricsStore
    @ObservedObject var settings: AppSettings

    @State private var scale: Double = 1

    private var network: NetworkSnapshot { store.snapshot.network }

    var body: some View {
        VStack(spacing: Space.m) {
            heroCard
            detailCard
            proxyCard
            Card {
                InfoNote("统计已排除 VPN、AirDrop 等会重复计数的虚拟接口；主接口按当前流量自动选择。")
            }
        }
        .onAppear { updateScale(peak, reset: true) }
        .onChange(of: peak) { _, newValue in
            updateScale(newValue)
        }
    }

    private var heroCard: some View {
        Card {
            VStack(alignment: .leading, spacing: Space.s) {
                CardTitle("网络", trailing: Format.interfaceName(network.primaryInterface))

                HStack(alignment: .firstTextBaseline, spacing: Space.l) {
                    metricColumn(
                        title: "下载",
                        value: Format.rate(network.downBytesPerSecond),
                        color: Theme.blue
                    )
                    Spacer(minLength: Space.s)
                    metricColumn(
                        title: "上传",
                        value: Format.rate(network.upBytesPerSecond),
                        color: Theme.teal,
                        alignment: .trailing
                    )
                }

                NetworkChart(
                    down: store.networkDownHistory,
                    up: store.networkUpHistory,
                    scale: scale
                )
                .frame(height: 64)

                HStack(spacing: Space.l) {
                    LegendDot(color: Theme.blue, text: "下载")
                    LegendDot(color: Theme.teal, text: "上传")
                    Spacer()
                    Text("峰值 \(Format.rate(scale))")
                        .font(Typo.caption)
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }

    private var detailCard: some View {
        Card {
            VStack(alignment: .leading, spacing: Space.s) {
                CardTitle("接口与累计流量")
                DetailRow("接口", Format.interfaceName(network.primaryInterface))
                DetailRow("本机地址", network.ipv4Address ?? "—")
                DetailRow("当前下载", Format.rate(network.downBytesPerSecond))
                DetailRow("当前上传", Format.rate(network.upBytesPerSecond))
                Divider().opacity(0.6)
                DetailRow("累计下载", Format.bytes(network.totalDown))
                DetailRow("累计上传", Format.bytes(network.totalUp))
                if network.isVPN {
                    DetailRow("VPN", "已连接")
                }
                DetailRow("采样间隔", "\(Int(store.currentInterval)) 秒")
            }
        }
    }

    private var proxyCard: some View {
        Button {
            store.showsProxy = true
        } label: {
            Card {
                VStack(alignment: .leading, spacing: Space.s) {
                    HStack(spacing: Space.s) {
                        Text("代理")
                            .font(Typo.cardTitle)
                        Spacer()
                        if network.proxy != nil {
                            TagPill(text: "已开启", color: Theme.green)
                        } else {
                            Text("未启用")
                                .font(Typo.caption)
                                .foregroundStyle(.tertiary)
                        }
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }

                    Text(proxyLine)
                        .font(Typo.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.9)
                }
            }
        }
        .buttonStyle(PressableButtonStyle())
        .help("配置系统代理、地址与绕过域名")
        .accessibilityLabel("代理设置")
    }

    private var proxyLine: String {
        if let proxy = network.proxy {
            return proxy.detailText
        }
        return "系统当前直连"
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

    private var peak: Double {
        max(store.networkDownHistory.max() ?? 0, store.networkUpHistory.max() ?? 0)
    }

    /// Grow the scale immediately when traffic spikes, but only shrink it once
    /// the peak has been far below for a while. Without the hysteresis the
    /// whole curve rescaled every second and looked like it was jittering.
    private func updateScale(_ peak: Double, reset: Bool = false) {
        let target = ChartScale.nice(max(peak * 1.15, 1))
        if reset || target > scale {
            scale = target
        } else if target < scale * 0.55 {
            scale = target
        }
    }
}