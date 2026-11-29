import SwiftUI

/// Secondary page reached from the Network tab. This is a direct editor for
/// the selected network service's HTTP/HTTPS proxy: address, port, enable
/// state and bypass domains. SOCKS/PAC are reported but not edited here.
struct ProxyTabView: View {
    @ObservedObject var store: MetricsStore

    @State private var services: [NetworkServiceInfo] = []
    @State private var selectedService = ""
    @State private var requestedService = ""
    @State private var loadedService = ""
    @State private var settings: ServiceProxySettings?
    @State private var server = ""
    @State private var port = ""
    @State private var bypass = ""
    @State private var appliedServer = ""
    @State private var appliedPort = ""
    @State private var appliedBypass = ""
    @State private var isLoading = true
    @State private var hasLoadedOnce = false
    @State private var loadGeneration = 0
    @State private var isWorking = false
    @State private var message: String?
    @State private var messageIsError = false
    @State private var messageIsReadError = false

    var body: some View {
        VStack(spacing: Space.m) {
            if isLoading && !hasLoadedOnce {
                LoadingCard()
            } else if services.isEmpty {
                Card {
                    VStack(alignment: .leading, spacing: Space.s) {
                        CardTitle("网络服务")
                        InfoNote("未找到任何网络服务，请在系统设置中启用或修复网络后重试。")
                    }
                }
            } else {
                VStack(spacing: Space.m) {
                    serviceCard
                    addressCard
                    bypassCard
                }
            }
        }
        .onAppear { reload() }
        .onChange(of: store.isPopoverVisible) { _, visible in
            // The administrator dialog is another app's window and hides the
            // popover; on reopen, reread the state the write actually left.
            // Never overwrite edits the user has not saved yet.
            guard visible, !selectedService.isEmpty, !hasUnsavedEdits else { return }
            reload(service: selectedService)
        }
    }

    // MARK: - Cards

    private var serviceCard: some View {
        Card {
            VStack(alignment: .leading, spacing: Space.s) {
                CardTitle("网络服务")

                HStack(spacing: Space.m) {
                    Text("服务")
                        .font(Typo.label)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: Space.xs)

                    Picker("", selection: $selectedService) {
                        ForEach(services) { service in
                            Text(service.displayName).tag(service.name)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 184)
                    .disabled(isWorking)
                }
                .onChange(of: selectedService) { _, newValue in
                    // Compare against the latest request, not the last applied
                    // read: a quick A → B → A switch must not be dropped, or
                    // the pending B read would snap the picker back to B.
                    guard newValue != requestedService else { return }
                    message = nil
                    messageIsReadError = false
                    reload(service: newValue)
                }

                HStack(spacing: Space.s) {
                    Text("HTTP / HTTPS")
                        .font(Typo.label)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if isLoading {
                        ProgressView()
                            .controlSize(.small)
                    }
                    TagPill(
                        text: settings?.httpStatus ?? "读取中…",
                        color: statusColor(settings?.httpStatus)
                    )
                }

                if settings?.otherProtocolsEnabled == true {
                    InfoNote("另检测到 SOCKS / PAC / 自动发现已开启；本页只编辑 HTTP 与 HTTPS。")
                }
            }
        }
    }

    private var addressCard: some View {
        Card {
            VStack(alignment: .leading, spacing: Space.s) {
                CardTitle("HTTP / HTTPS 代理")

                fieldRow("服务器") {
                    TextField("例如 127.0.0.1", text: $server)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .font(Typo.label)
                        .disabled(isLoading || isWorking)
                }

                fieldRow("端口") {
                    TextField("7890", text: $port)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .font(Typo.label)
                        .frame(width: 72)
                        .disabled(isLoading || isWorking)
                }

                PrimaryActionButton(
                    title: "保存并启用",
                    hint: "保存后立即开启",
                    busy: isWorking,
                    disabled: isLoading
                ) {
                    saveAndEnable()
                }

                HStack(spacing: Space.m) {
                    Button("关闭 HTTP / HTTPS 代理") {
                        disable()
                    }
                    .buttonStyle(.plain)
                    .font(Typo.labelMedium)
                    .foregroundStyle(Theme.red)
                    .disabled(isWorking || isLoading)

                    Spacer()
                }
                .frame(minHeight: 20)

                if let message {
                    Text(message)
                        .font(Typo.caption)
                        .foregroundStyle(messageIsError ? Theme.red : Theme.green)
                        .fixedSize(horizontal: false, vertical: true)
                }

                InfoNote("保存会同时写入 HTTP 和 HTTPS；关闭只关闭开关，地址和端口会保留。修改需要一次管理员授权。")
            }
        }
    }

    private var bypassCard: some View {
        Card {
            VStack(alignment: .leading, spacing: Space.s) {
                CardTitle("绕过域名")

                TextField("以空格分隔，例如 *.local 192.168.1.*", text: $bypass)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .font(Typo.label)
                    .disabled(isLoading || isWorking)

                HStack(spacing: Space.m) {
                    Button("恢复推荐") {
                        bypass = ProxyManager.recommendedBypassDomains.joined(separator: " ")
                    }
                    .buttonStyle(.plain)
                    .font(Typo.labelMedium)
                    .foregroundStyle(Theme.blue)
                    .disabled(isLoading || isWorking)

                    Spacer()

                    Button("保存绕过域名") {
                        saveBypass()
                    }
                    .buttonStyle(.plain)
                    .font(Typo.labelMedium)
                    .foregroundStyle(Theme.blue)
                    .disabled(isLoading || isWorking)
                }
                .frame(minHeight: 20)

                InfoNote("空格或逗号分隔多个域名。恢复推荐只填入输入框，保存后生效；每次保存需要一次管理员授权。")
            }
        }
    }

    // MARK: - Rows

    private func fieldRow<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: Space.m) {
            Text(label)
                .font(Typo.label)
                .foregroundStyle(.secondary)
            Spacer(minLength: Space.xs)
            content()
        }
        .frame(minHeight: 22)
    }

    private func statusColor(_ status: String?) -> Color {
        switch status {
        case "已开启": return Theme.green
        case "部分开启": return Theme.orange
        default: return Color.secondary
        }
    }

    // MARK: - Operations

    @MainActor
    private func reload(service: String? = nil) {
        loadGeneration += 1
        let generation = loadGeneration
        requestedService = service ?? selectedService
        isLoading = true

        Task { @MainActor in
            let data = await ProxyManager.load(service: service)
            // A quick service switch can finish two reads out of order; only
            // the newest request may update the fields.
            guard generation == loadGeneration else { return }

            services = data.services
            if let settings = data.settings {
                apply(settings)
                // A successful reread supersedes an earlier read error, but
                // must not wipe a save/disable result message.
                if messageIsReadError {
                    message = nil
                    messageIsError = false
                    messageIsReadError = false
                }
            } else {
                settings = nil
                server = ""
                port = ""
                bypass = ""
                appliedServer = ""
                appliedPort = ""
                appliedBypass = ""
                if !data.services.isEmpty {
                    message = "无法读取 \(data.service) 的代理设置。"
                    messageIsError = true
                    messageIsReadError = true
                }
            }
            requestedService = data.service
            loadedService = data.service
            selectedService = data.service
            hasLoadedOnce = true
            isLoading = false
        }
    }

    private func apply(_ settings: ServiceProxySettings) {
        self.settings = settings
        server = settings.sharedServer
        port = settings.sharedPort > 0 ? String(settings.sharedPort) : ""
        bypass = settings.bypassDomains.joined(separator: " ")
        appliedServer = server
        appliedPort = port
        appliedBypass = bypass
    }

    private var hasUnsavedEdits: Bool {
        server != appliedServer || port != appliedPort || bypass != appliedBypass
    }

    @MainActor
    private func saveAndEnable() {
        guard !isWorking, !isLoading else { return }
        guard let portNumber = Int(port), portNumber > 0 else {
            message = "端口必须是 1-65535 之间的数字。"
            messageIsError = true
            messageIsReadError = false
            return
        }

        let domains = ProxyManager.parseDomains(bypass)
        let service = selectedService
        isWorking = true
        message = nil
        messageIsError = false
        messageIsReadError = false

        Task {
            do {
                try await ProxyManager.saveAndEnable(
                    service: service,
                    host: server,
                    port: portNumber,
                    bypassDomains: domains.isEmpty ? nil : domains
                )
                message = "已保存并启用 \(service) 的 HTTP/HTTPS 代理。"
                messageIsError = false
            } catch {
                message = error.localizedDescription
                messageIsError = true
            }
            isWorking = false
            reload(service: service)
        }
    }

    @MainActor
    private func disable() {
        guard !isWorking, !isLoading else { return }
        let service = selectedService
        isWorking = true
        message = nil
        messageIsError = false
        messageIsReadError = false

        Task {
            do {
                try await ProxyManager.disable(service: service)
                message = "已关闭 \(service) 的 HTTP/HTTPS 代理，地址和端口保留。"
                messageIsError = false
            } catch {
                message = error.localizedDescription
                messageIsError = true
            }
            isWorking = false
            reload(service: service)
        }
    }

    @MainActor
    private func saveBypass() {
        guard !isWorking, !isLoading else { return }
        let domains = ProxyManager.parseDomains(bypass)
        guard !domains.isEmpty else {
            message = "绕过域名不能为空。"
            messageIsError = true
            messageIsReadError = false
            return
        }

        let service = selectedService
        isWorking = true
        message = nil
        messageIsError = false
        messageIsReadError = false

        Task {
            do {
                try await ProxyManager.updateBypass(service: service, domains: domains)
                message = "已更新 \(service) 的绕过域名。"
                messageIsError = false
            } catch {
                message = error.localizedDescription
                messageIsError = true
            }
            isWorking = false
            reload(service: service)
        }
    }
}
