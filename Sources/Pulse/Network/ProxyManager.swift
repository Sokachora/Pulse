import AppKit
import Foundation
import SystemConfiguration

/// Direct editor for the system HTTP/HTTPS proxy.
///
/// Reads and writes go through `networksetup`, which keeps the configured
/// server and port even while the proxy is off. Writes need one administrator
/// prompt. Pulse does not touch VPN, DNS, SOCKS/PAC settings or proxy clients.
enum ProxyManager {
    enum Failure: LocalizedError {
        case invalidInput(String)
        case cancelled
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .invalidInput(let message):
                return message
            case .cancelled:
                return "已取消管理员授权，系统代理未修改。"
            case .failed(let message):
                return message.isEmpty ? "修改系统代理失败。" : message
            }
        }
    }

    /// The same bypass list the user's `proxy-manager.sh` writes.
    static let recommendedBypassDomains = [
        "*.local",
        "169.254/16",
        "192.168.1.*",
        "localhost",
        "127.0.0.1",
    ]

    struct PageData: Sendable {
        var services: [NetworkServiceInfo]
        var service: String
        var settings: ServiceProxySettings?
    }

    // MARK: - Loading

    /// Reads the service list and the selected service's settings off the main
    /// thread. Five short `networksetup` reads are involved, so doing this
    /// synchronously in a SwiftUI body would stutter the panel.
    static func load(service: String? = nil) async -> PageData {
        await Task.detached(priority: .userInitiated) {
            let services = listNetworkServices()
            let target = service
                ?? activeServiceName()
                ?? services.first(where: { !$0.isDisabled })?.name
                ?? services.first?.name
                ?? "Wi-Fi"
            return PageData(
                services: services,
                service: target,
                settings: readSettings(service: target)
            )
        }.value
    }

    static func listNetworkServices() -> [NetworkServiceInfo] {
        parseServices(run(["-listallnetworkservices"]).output)
    }

    static func readSettings(service: String) -> ServiceProxySettings? {
        let web = run(["-getwebproxy", service])
        // `networksetup` prints an error and exits 8 for an unknown service.
        guard web.status == 0, let webValues = parseProxyValues(web.output) else {
            return nil
        }
        let secure = run(["-getsecurewebproxy", service])
        let secureValues = parseProxyValues(secure.output)
            ?? (enabled: false, server: "", port: 0)
        let socks = run(["-getsocksfirewallproxy", service])
        let socksValues = parseProxyValues(socks.output)
            ?? (enabled: false, server: "", port: 0)
        let pac = run(["-getautoproxyurl", service])
        let auto = run(["-getproxyautodiscovery", service])
        let bypass = run(["-getproxybypassdomains", service])
        let pacValues = parsePAC(pac.output)

        return ServiceProxySettings(
            service: service,
            httpEnabled: webValues.enabled,
            httpServer: webValues.server,
            httpPort: webValues.port,
            httpsEnabled: secureValues.enabled,
            httpsServer: secureValues.server,
            httpsPort: secureValues.port,
            socksEnabled: socksValues.enabled,
            socksServer: socksValues.server,
            socksPort: socksValues.port,
            pacEnabled: pacValues.enabled,
            pacURL: pacValues.url,
            autoDiscoveryEnabled: parseAutoDiscovery(auto.output),
            bypassDomains: parseBypass(bypass.output)
        )
    }

    // MARK: - Writes

    static func saveAndEnable(
        service: String,
        host: String,
        port: Int,
        bypassDomains: [String]?
    ) async throws {
        let host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else {
            throw Failure.invalidInput("服务器地址不能为空。")
        }
        guard (1...65535).contains(port) else {
            throw Failure.invalidInput("端口必须是 1-65535 之间的数字。")
        }
        try await runAsAdmin(
            enableCommands(
                service: service,
                host: host,
                port: port,
                bypassDomains: bypassDomains
            )
        )
    }

    static func disable(service: String) async throws {
        try await runAsAdmin(disableCommands(service: service))
    }

    static func updateBypass(service: String, domains: [String]) async throws {
        guard !domains.isEmpty else {
            throw Failure.invalidInput("绕过域名不能为空。")
        }
        try await runAsAdmin(bypassCommands(service: service, domains: domains))
    }

    // MARK: - Command building (testable)

    static func enableCommands(
        service: String,
        host: String,
        port: Int,
        bypassDomains: [String]?
    ) -> [String] {
        let tool = "/usr/sbin/networksetup"
        let target = shellQuote(service)
        var commands = [
            "\(tool) -setwebproxy \(target) \(shellQuote(host)) \(port)",
            "\(tool) -setsecurewebproxy \(target) \(shellQuote(host)) \(port)",
            "\(tool) -setwebproxystate \(target) on",
            "\(tool) -setsecurewebproxystate \(target) on",
        ]
        if let bypassDomains, !bypassDomains.isEmpty {
            commands.append(bypassCommand(service: service, domains: bypassDomains))
        }
        return commands
    }

    static func disableCommands(service: String) -> [String] {
        let tool = "/usr/sbin/networksetup"
        let target = shellQuote(service)
        return [
            "\(tool) -setwebproxystate \(target) off",
            "\(tool) -setsecurewebproxystate \(target) off",
        ]
    }

    static func bypassCommands(service: String, domains: [String]) -> [String] {
        domains.isEmpty ? [] : [bypassCommand(service: service, domains: domains)]
    }

    private static func bypassCommand(service: String, domains: [String]) -> String {
        let quoted = domains.map(shellQuote).joined(separator: " ")
        return "/usr/sbin/networksetup -setproxybypassdomains \(shellQuote(service)) \(quoted)"
    }

    static func appleScript(for commands: [String]) -> String {
        let script = commands
            .joined(separator: " && ")
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
        return "do shell script \"\(script)\" with administrator privileges"
    }

    static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func openNetworkSettings() {
        let candidates = [
            "x-apple.systempreferences:com.apple.Network-Settings.extension",
            "x-apple.systempreferences:com.apple.preference.network",
        ]
        for raw in candidates {
            if let url = URL(string: raw), NSWorkspace.shared.open(url) {
                return
            }
        }
    }

    // MARK: - Parsing (testable)

    static func parseServices(_ output: String) -> [NetworkServiceInfo] {
        var services: [NetworkServiceInfo] = []
        for rawLine in output.split(separator: "\n") {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty,
                  !line.hasPrefix("An asterisk"),
                  !line.hasPrefix("**") else { continue }
            var disabled = false
            if line.hasPrefix("*") {
                disabled = true
                line.removeFirst()
                line = line.trimmingCharacters(in: .whitespaces)
            }
            guard !line.isEmpty else { continue }
            services.append(NetworkServiceInfo(name: line, isDisabled: disabled))
        }
        return services
    }

    /// `Enabled: Yes`, `Server: 127.0.0.1`, `Port: 7890`.
    static func parseProxyValues(
        _ output: String
    ) -> (enabled: Bool, server: String, port: Int)? {
        var enabled = false
        var server = ""
        var port = 0
        var sawAny = false

        for rawLine in output.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: colon)...]
                .trimmingCharacters(in: .whitespaces)
            switch key {
            case "Enabled":
                enabled = value.caseInsensitiveCompare("Yes") == .orderedSame
                sawAny = true
            case "Server":
                server = value
                sawAny = true
            case "Port":
                port = Int(value) ?? 0
                sawAny = true
            default:
                break
            }
        }
        return sawAny ? (enabled, server, port) : nil
    }

    static func parsePAC(_ output: String) -> (url: String, enabled: Bool) {
        var url = ""
        var enabled = false
        for rawLine in output.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: colon)...]
                .trimmingCharacters(in: .whitespaces)
            switch key {
            case "URL":
                url = value
            case "Enabled":
                enabled = value.caseInsensitiveCompare("Yes") == .orderedSame
            default:
                break
            }
        }
        return (url, enabled)
    }

    static func parseAutoDiscovery(_ output: String) -> Bool {
        for rawLine in output.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            guard key == "Auto Proxy Discovery" else { continue }
            let value = line[line.index(after: colon)...]
                .trimmingCharacters(in: .whitespaces)
            return value.caseInsensitiveCompare("On") == .orderedSame
        }
        return false
    }

    static func parseBypass(_ output: String) -> [String] {
        output.split(separator: "\n").compactMap { rawLine in
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty,
                  !line.hasPrefix("** Error"),
                  !line.hasPrefix("There aren't any bypass domains"),
                  !line.contains("proxies = nil") else { return nil }
            return line
        }
    }

    /// Splits the editor's bypass text on whitespace or commas, preserving
    /// order and dropping duplicates.
    static func parseDomains(_ text: String) -> [String] {
        var seen = Set<String>()
        return text
            .split(whereSeparator: { $0.isWhitespace || $0 == "," })
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    // MARK: - Active service

    /// Service name (for example "Wi-Fi" or "USB 10/100/1000 LAN") that macOS
    /// currently routes IPv4 through. `networksetup` takes this name, not the
    /// BSD interface (`en0`).
    static func activeServiceName() -> String? {
        guard let store = SCDynamicStoreCreate(
            nil,
            "Pulse" as CFString,
            nil,
            nil
        ),
            let value = SCDynamicStoreCopyValue(
                store,
                "State:/Network/Global/IPv4" as CFString
            ),
            let ipv4 = value as? [String: Any],
            let primaryID = ipv4["PrimaryService"] as? String,
            let preferences = SCPreferencesCreate(
                nil,
                "Pulse" as CFString,
                nil
            ),
            let services = SCNetworkServiceCopyAll(preferences)
        else { return nil }

        let count = CFArrayGetCount(services)
        for index in 0..<count {
            guard let raw = CFArrayGetValueAtIndex(services, index) else { continue }
            let service = unsafeBitCast(raw, to: SCNetworkService.self)
            guard let id = SCNetworkServiceGetServiceID(service) as String?,
                  id == primaryID,
                  let name = SCNetworkServiceGetName(service) as String?
            else { continue }
            return name
        }
        return nil
    }

    // MARK: - Process helpers

    private struct CommandResult {
        var status: Int32
        var output: String
    }

    private static func run(_ arguments: [String]) -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/networksetup")
        process.arguments = arguments

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        do {
            try process.run()
        } catch {
            return CommandResult(status: 127, output: error.localizedDescription)
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return CommandResult(
            status: process.terminationStatus,
            output: String(data: data, encoding: .utf8) ?? ""
        )
    }

    private static func runAsAdmin(_ commands: [String]) async throws {
        guard !commands.isEmpty else { return }
        let source = appleScript(for: commands)

        try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-e", source]

                let errorPipe = Pipe()
                process.standardError = errorPipe
                process.standardOutput = FileHandle.nullDevice

                do {
                    try process.run()
                } catch {
                    continuation.resume(
                        throwing: Failure.failed(
                            "无法启动管理员授权流程：\(error.localizedDescription)"
                        )
                    )
                    return
                }

                // Drain before waiting, or a chatty child can fill the pipe and
                // deadlock. networksetup is quiet, but one script may run five
                // commands when the bypass list is included.
                let data = errorPipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                let output = String(data: data, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

                guard process.terminationStatus == 0 else {
                    if output.contains("-128")
                        || output.localizedCaseInsensitiveContains("cancel") {
                        continuation.resume(throwing: Failure.cancelled)
                    } else {
                        continuation.resume(throwing: Failure.failed(output))
                    }
                    return
                }
                continuation.resume()
            }
        }
    }
}
