import AppKit
import SwiftUI

struct PopoverView: View {
    @ObservedObject var store: MetricsStore
    @ObservedObject var settings: AppSettings

    @State private var showPurgeConfirm = false
    @State private var processPendingKill: TopProcess?
    /// True when the scroll content is at its end (or fits without scrolling),
    /// which lets the bottom fade disappear instead of covering the last card.
    @State private var scrollAtEnd = true

    var body: some View {
        VStack(spacing: Space.m) {
            header

            if showsPressureBanner {
                PressureBanner(
                    pressure: store.snapshot.memory.pressure,
                    seconds: store.pressureWarningSeconds
                )
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            ZStack(alignment: .bottom) {
                NoScrollerScrollView(
                    resetToken: scrollResetToken,
                    isAtEnd: $scrollAtEnd
                ) {
                    VStack(spacing: Space.m) {
                        content
                    }
                }

                if !scrollAtEnd {
                    Rectangle()
                        .fill(.ultraThinMaterial)
                        .frame(height: 18)
                        .mask(
                            LinearGradient(
                                colors: [.clear, .black],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .allowsHitTesting(false)
                }
            }
            .frame(maxHeight: .infinity)

            if showsMemoryAction {
                PrimaryActionButton(
                    title: store.isPurging ? "正在释放…" : "释放内存",
                    hint: store.isPurging
                        ? "请输入管理员密码"
                        : "可清缓存 \(Format.bytes(store.snapshot.memory.cached))",
                    busy: store.isPurging
                ) {
                    showPurgeConfirm = true
                }
            }

            StatusStrip(
                snapshot: store.snapshot,
                memoryPercent: store.memoryPercent,
                updated: store.lastUpdated,
                interval: store.currentInterval,
                isSampling: store.isPopoverVisible
            )
        }
        .padding(Space.l)
        .frame(width: 344, height: 540)
        .animation(.easeInOut(duration: 0.2), value: store.snapshot.memory.pressure)
        .animation(.easeInOut(duration: 0.2), value: store.showsSettings)
        .animation(.easeInOut(duration: 0.2), value: store.showsProxy)
        .animation(.easeInOut(duration: 0.2), value: toastText)
        .overlay(alignment: .bottom) { toast }
        .alert("释放内存？", isPresented: $showPurgeConfirm) {
            Button("取消", role: .cancel) {}
            Button("继续") {
                store.releaseMemory()
            }
        } message: {
            Text("将请求管理员权限运行 purge，清理 inactive 文件缓存。不会结束 App；缓存之后会重新建立，过程可能让系统短暂变慢。")
        }
        .alert(
            "结束进程？",
            isPresented: Binding(
                get: { processPendingKill != nil },
                set: { if !$0 { processPendingKill = nil } }
            ),
            presenting: processPendingKill
        ) { process in
            Button("取消", role: .cancel) {}
            Button("结束 \(process.name)", role: .destructive) {
                store.terminate(process)
            }
        } message: { process in
            Text("将向 \(process.name)（PID \(process.pid)）发送 SIGTERM，未保存的工作可能丢失。")
        }
    }

    // MARK: - Header

    @ViewBuilder
    private var header: some View {
        if store.showsSettings {
            HStack(spacing: Space.s) {
                Button {
                    store.showsSettings = false
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("返回")
                .accessibilityLabel("返回")

                Text("设置")
                    .font(Typo.emphasis)

                Spacer()

                Text("偏好与数据")
                    .font(Typo.caption)
                    .foregroundStyle(.tertiary)
            }
            .frame(height: 30)
        } else if store.showsProxy {
            HStack(spacing: Space.s) {
                Button {
                    store.showsProxy = false
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("返回网络")
                .accessibilityLabel("返回网络")

                Text("代理")
                    .font(Typo.emphasis)

                Spacer()

                Text("系统网络")
                    .font(Typo.caption)
                    .foregroundStyle(.tertiary)
            }
            .frame(height: 30)
        } else {
            PopoverTabBar(
                selection: $store.selectedTab,
                onSettings: { store.showsSettings = true }
            )
        }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if store.showsSettings {
            SettingsTabView(store: store, settings: settings)
        } else if store.showsProxy {
            ProxyTabView(store: store)
        } else if store.lastUpdated == nil {
            LoadingCard()
        } else {
            switch store.selectedTab {
            case .overview:
                OverviewTab(store: store, settings: settings)
            case .cpu:
                CPUTab(
                    store: store,
                    settings: settings,
                    onTerminate: { processPendingKill = $0 }
                )
            case .memory:
                MemoryTab(
                    store: store,
                    settings: settings,
                    onTerminate: { processPendingKill = $0 }
                )
            case .network:
                NetworkTab(store: store, settings: settings)
            case .energy:
                EnergyTab(store: store)
            case .disk:
                DiskTab(store: store, settings: settings)
            }
        }
    }

    // MARK: - Helpers

    private var showsPressureBanner: Bool {
        !store.showsSettings && !store.showsProxy
            && store.snapshot.memory.pressure != .normal
    }

    private var showsMemoryAction: Bool {
        !store.showsSettings && !store.showsProxy
            && store.selectedTab == .memory && store.lastUpdated != nil
    }

    private var scrollResetToken: Int {
        if store.showsSettings { return 99 }
        if store.showsProxy { return 98 }
        return PopoverTab.allCases.firstIndex(of: store.selectedTab) ?? 0
    }

    private var toastText: String? {
        store.processMessage ?? store.purgeMessage
    }

    @ViewBuilder
    private var toast: some View {
        if let text = toastText {
            ToastView(text: text) {
                store.clearProcessMessage()
                store.clearPurgeMessage()
            }
            .padding(.horizontal, Space.l)
            .padding(.bottom, 40)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}