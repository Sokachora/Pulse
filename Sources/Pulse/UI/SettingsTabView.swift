import AppKit
import SwiftUI

struct SettingsTabView: View {
    @ObservedObject var store: MetricsStore
    @ObservedObject var settings: AppSettings

    @State private var showClearHistoryConfirm = false

    var body: some View {
        VStack(spacing: Space.m) {
            menuBarCard
            samplingCard
            startupCard
            dataCard
            aboutCard
        }
        .onAppear {
            settings.refreshLaunchAtLoginStatus()
        }
        .alert("清空历史？", isPresented: $showClearHistoryConfirm) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) {
                store.clearHistory()
            }
        } message: {
            Text("将删除本机保存的全部采样（最多 \(settings.historyRetentionDays) 天），此操作不可恢复；当前内存中的曲线也会清空。")
        }
    }

    private var menuBarCard: some View {
        Card {
            VStack(alignment: .leading, spacing: Space.s) {
                CardTitle("菜单栏")

                settingRow("显示内容") {
                    Picker("", selection: $settings.menuBarMetric) {
                        ForEach(MenuBarMetric.allCases) { metric in
                            Text(metric.title).tag(metric)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 150)
                }

                settingRow("迷你图表") {
                    Toggle("", isOn: $settings.menuBarChart)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .disabled(settings.menuBarMetric == .iconOnly)
                }

                InfoNote("图表显示最近 60 个采样点；仅图标模式不显示数值和图表。")
            }
        }
    }

    private var samplingCard: some View {
        Card {
            VStack(alignment: .leading, spacing: Space.s) {
                CardTitle("采样")

                settingRow("面板打开时") {
                    Picker("", selection: $settings.visibleInterval) {
                        ForEach(AppSettings.visibleIntervalChoices, id: \.self) { interval in
                            Text("\(Int(interval)) 秒").tag(interval)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 168)
                }

                settingRow("仅菜单栏时") {
                    Picker("", selection: $settings.idleInterval) {
                        ForEach(AppSettings.idleIntervalChoices, id: \.self) { interval in
                            Text("\(Int(interval)) 秒").tag(interval)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 100)
                }

                InfoNote("睡眠时暂停采样；低电量模式下自动降频。SMC 与进程扫描只在对应页面需要时运行。")
            }
        }
    }

    private var startupCard: some View {
        Card {
            VStack(alignment: .leading, spacing: Space.s) {
                CardTitle("启动与提醒")

                settingRow("登录时启动") {
                    Toggle("", isOn: Binding(
                        get: { settings.launchAtLogin },
                        set: { settings.setLaunchAtLogin($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }

                if let message = settings.launchAtLoginMessage {
                    InfoNote(message)
                }

                if settings.launchAtLoginPendingApproval {
                    Button("打开登录项设置…") {
                        LaunchAtLogin.openLoginItemsSettings()
                    }
                    .buttonStyle(.plain)
                    .font(Typo.labelMedium)
                    .foregroundStyle(Theme.blue)
                }

                Divider().opacity(0.6)

                settingRow("内存压力通知") {
                    Toggle("", isOn: Binding(
                        get: { settings.notificationsEnabled },
                        set: { settings.setNotificationsEnabled($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }

                if let message = settings.notificationMessage {
                    InfoNote(message)
                }

                InfoNote("压力持续 5 分钟（严重时 1 分钟）提醒一次，30 分钟内不重复。默认关闭。")
            }
        }
    }

    private var dataCard: some View {
        Card {
            VStack(alignment: .leading, spacing: Space.s) {
                CardTitle("数据")

                settingRow("保留历史") {
                    Picker("", selection: $settings.historyRetentionDays) {
                        ForEach(AppSettings.historyRetentionChoices, id: \.self) { days in
                            Text("\(days) 天").tag(days)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 100)
                }

                HStack(spacing: Space.m) {
                    Button(store.isExportingHistory ? "正在导出…" : "导出历史 CSV") {
                        store.exportHistory()
                    }
                    .buttonStyle(.plain)
                    .font(Typo.labelMedium)
                    .foregroundStyle(store.isExportingHistory ? Color.secondary : Theme.blue)
                    .disabled(store.isExportingHistory)

                    Spacer()

                    Text(storageSummary)
                        .font(Typo.caption)
                        .foregroundStyle(.tertiary)
                }
                .frame(minHeight: 20)

                HStack(spacing: Space.m) {
                    Button("复制 SMC 探测结果") {
                        ProbeCommand.copyReportWithConfirmation()
                    }
                    .buttonStyle(.plain)
                    .font(Typo.labelMedium)
                    .foregroundStyle(Theme.blue)

                    Spacer()
                }
                .frame(minHeight: 20)

                HStack(spacing: Space.m) {
                    Button("清空历史…") {
                        showClearHistoryConfirm = true
                    }
                    .buttonStyle(.plain)
                    .font(Typo.labelMedium)
                    .foregroundStyle(Theme.red)

                    Spacer()
                }
                .frame(minHeight: 20)

                InfoNote(
                    "历史保存在本机 Application Support，退出后仍保留；CSV 导出覆盖保留范围内的全部采样，"
                        + "包含 CPU、内存、网络、磁盘、电池，不包含进程名等个人信息。"
                )
            }
        }
    }

    private var storageSummary: String {
        guard store.historyStorageAvailable else {
            return "\(store.history.count) 条 · 仅本次运行"
        }
        let size = Format.bytes(UInt64(max(0, store.historyBytes)))
        return "\(store.historyRecordCount) 条 · \(size)"
    }

    private var aboutCard: some View {
        Card {
            VStack(alignment: .leading, spacing: Space.s) {
                CardTitle("关于")

                DetailRow("版本", appVersion)
                DetailRow("机型", SystemInfo.model)
                DetailRow("芯片", chipText)
                DetailRow("系统", SystemInfo.operatingSystem)
                DetailRow(
                    "风扇读取",
                    store.snapshot.sensors.fans.isEmpty ? "SMC 未暴露" : "只读"
                )
                DetailRow(
                    "本地数据",
                    store.historyStorageAvailable
                        ? "\(store.historyRecordCount) 条已保存"
                        : "仅本次运行"
                )

                InfoNote("完全本地运行，不联网、不收集遥测。")
            }
        }
    }

    private func settingRow<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(spacing: Space.m) {
            Text(title)
                .font(Typo.label)
                .foregroundStyle(.secondary)
            Spacer(minLength: Space.m)
            content()
                .frame(width: 168, alignment: .trailing)
        }
        .frame(minHeight: 20)
    }

    /// Intel chips have a very long marketing string; the About card only has
    /// room for the model number (Apple Silicon strings pass through).
    private var chipText: String {
        let chip = SystemInfo.chip
        if let range = chip.range(of: #"i[0-9]-[0-9A-Za-z]+"#, options: .regularExpression) {
            return "Intel " + String(chip[range])
        }
        return chip
    }

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "0.2.0"
        let build = info?["CFBundleVersion"] as? String ?? "dev"
        return "\(short) (\(build))"
    }
}