import Foundation

enum MemoryPressure: String, Sendable {
    case normal
    case warning
    case critical

    var label: String {
        switch self {
        case .normal: return "正常"
        case .warning: return "警告"
        case .critical: return "严重"
        }
    }
}

struct CPUSnapshot: Sendable {
    var totalUsage: Double = 0
    var user: Double = 0
    var system: Double = 0
    var idle: Double = 100
    var perCore: [Double] = []
    var performanceCores: Int = 0
    var efficiencyCores: Int = 0
    var loadAverage: [Double] = [0, 0, 0]
}

struct MemorySnapshot: Sendable {
    var total: UInt64 = 0
    var used: UInt64 = 0
    var app: UInt64 = 0
    var wired: UInt64 = 0
    var compressed: UInt64 = 0
    var cached: UInt64 = 0
    var free: UInt64 = 0
    var swapUsed: UInt64 = 0
    var swapTotal: UInt64 = 0
    var pressure: MemoryPressure = .normal

    var usedFraction: Double {
        guard total > 0 else { return 0 }
        return min(1, max(0, Double(used) / Double(total)))
    }
}

struct NetworkSnapshot: Sendable {
    var downBytesPerSecond: Double = 0
    var upBytesPerSecond: Double = 0
    var totalDown: UInt64 = 0
    var totalUp: UInt64 = 0
    var primaryInterface: String = "—"
    /// IPv4 of the primary interface, used as the at-a-glance connection hint.
    var ipv4Address: String?
    /// True when a utun interface has a routable IPv4, i.e. a VPN is up.
    var isVPN: Bool = false
    /// Full effective system proxy configuration for the active service.
    var proxyConfiguration: ProxyConfiguration?

    /// Compact summary used by the overview card and the inline network rows.
    var proxy: ProxySummary? { proxyConfiguration?.summary }
}

struct ProxyEndpoint: Codable, Sendable, Equatable {
    var host: String
    var port: Int?

    /// `host:port`, or just the host when the system did not report a port.
    var displayText: String {
        guard let port else { return host }
        return "\(host):\(port)"
    }
}

/// Effective system proxy settings. Every field is independently switchable:
/// Clash/Surge typically enable HTTP, HTTPS and SOCKS together, while a PAC
/// setup only fills `pacURL`.
struct ProxyConfiguration: Codable, Sendable, Equatable {
    var http: ProxyEndpoint?
    var https: ProxyEndpoint?
    var socks: ProxyEndpoint?
    var pacURL: String?
    var autoDiscovery: Bool = false

    init(
        http: ProxyEndpoint? = nil,
        https: ProxyEndpoint? = nil,
        socks: ProxyEndpoint? = nil,
        pacURL: String? = nil,
        autoDiscovery: Bool = false
    ) {
        self.http = http
        self.https = https
        self.socks = socks
        self.pacURL = pacURL
        self.autoDiscovery = autoDiscovery
    }

    private enum CodingKeys: String, CodingKey {
        case http
        case https
        case socks
        case pacURL
        case autoDiscovery
    }

    /// Tolerant decoding matters here because the remembered config outlives
    /// app upgrades; a field added later must not invalidate it.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        http = try container.decodeIfPresent(ProxyEndpoint.self, forKey: .http)
        https = try container.decodeIfPresent(ProxyEndpoint.self, forKey: .https)
        socks = try container.decodeIfPresent(ProxyEndpoint.self, forKey: .socks)
        pacURL = try container.decodeIfPresent(String.self, forKey: .pacURL)
        autoDiscovery = try container.decodeIfPresent(Bool.self, forKey: .autoDiscovery) ?? false
    }

    var isEnabled: Bool {
        http != nil || https != nil || socks != nil
            || pacURL != nil || autoDiscovery
    }

    /// One-line summary, preferring the most direct protocol so the UI does not
    /// show the same tunnel three times.
    var summary: ProxySummary? {
        if let socks {
            return ProxySummary(kind: .socks, host: socks.host, port: socks.port)
        }
        if let https {
            return ProxySummary(kind: .https, host: https.host, port: https.port)
        }
        if let http {
            return ProxySummary(kind: .http, host: http.host, port: http.port)
        }
        if let pacURL {
            return ProxySummary(
                kind: .pac,
                host: pacURL.isEmpty ? nil : pacURL,
                port: nil
            )
        }
        if autoDiscovery {
            return ProxySummary(kind: .auto, host: nil, port: nil)
        }
        return nil
    }

    /// Protocol rows for the proxy detail page, in display order.
    var entries: [(label: String, value: String)] {
        var rows: [(String, String)] = []
        if let http {
            rows.append(("HTTP", http.displayText))
        }
        if let https {
            rows.append(("HTTPS", https.displayText))
        }
        if let socks {
            rows.append(("SOCKS", socks.displayText))
        }
        if let pacURL {
            rows.append(("PAC", pacURL.isEmpty ? "已启用" : pacURL))
        }
        if autoDiscovery {
            rows.append(("自动发现", "已启用"))
        }
        return rows
    }
}

/// One entry from `networksetup -listallnetworkservices`.
struct NetworkServiceInfo: Identifiable, Sendable, Equatable {
    var name: String
    /// An asterisk-prefixed service is disabled by the system, not by Pulse.
    var isDisabled: Bool

    var id: String { name }

    var displayName: String {
        isDisabled ? "（已停用）\(name)" : name
    }
}

/// The per-service proxy state read from `networksetup`. Unlike the effective
/// `ProxyConfiguration`, this keeps server, port and bypass domains even while
/// the proxy is switched off, which is what the in-app editor needs.
struct ServiceProxySettings: Sendable, Equatable {
    var service: String
    var httpEnabled: Bool = false
    var httpServer: String = ""
    var httpPort: Int = 0
    var httpsEnabled: Bool = false
    var httpsServer: String = ""
    var httpsPort: Int = 0
    var socksEnabled: Bool = false
    var socksServer: String = ""
    var socksPort: Int = 0
    var pacEnabled: Bool = false
    var pacURL: String = ""
    var autoDiscoveryEnabled: Bool = false
    var bypassDomains: [String] = []

    /// HTTP and HTTPS are edited together, matching the usual client setup.
    var httpStatus: String {
        if httpEnabled && httpsEnabled { return "已开启" }
        if httpEnabled || httpsEnabled { return "部分开启" }
        return "已关闭"
    }

    var isEnabled: Bool {
        httpEnabled || httpsEnabled
            || socksEnabled || pacEnabled || autoDiscoveryEnabled
    }

    /// Protocols Pulse does not edit; surfaced so the editor never hides them.
    var otherProtocolsEnabled: Bool {
        socksEnabled || pacEnabled || autoDiscoveryEnabled
    }

    /// The endpoint the fields should prefill from. Prefer an enabled
    /// protocol so a retained value on a disabled protocol cannot silently
    /// replace the live endpoint when the editor saves both.
    var sharedServer: String {
        if httpEnabled, !httpServer.isEmpty { return httpServer }
        if httpsEnabled, !httpsServer.isEmpty { return httpsServer }
        return !httpServer.isEmpty ? httpServer : httpsServer
    }

    var sharedPort: Int {
        if httpEnabled, httpPort > 0 { return httpPort }
        if httpsEnabled, httpsPort > 0 { return httpsPort }
        return httpPort > 0 ? httpPort : httpsPort
    }
}

/// Read-only summary of the system HTTP/HTTPS/SOCKS/PAC proxy settings.
struct ProxySummary: Sendable, Equatable {
    enum Kind: String, Sendable {
        case http
        case https
        case socks
        case pac
        case auto
    }

    var kind: Kind
    var host: String?
    var port: Int?

    /// Compact form for the overview card: `127.0.0.1:7890`, `PAC`, …
    var displayText: String {
        switch kind {
        case .pac:
            return "PAC"
        case .auto:
            return "自动发现"
        case .http, .https, .socks:
            guard let host, !host.isEmpty else { return "已启用" }
            return port.map { "\(host):\($0)" } ?? host
        }
    }

    /// Short type label for the network detail rows.
    var typeLabel: String {
        switch kind {
        case .http: return "HTTP"
        case .https: return "HTTPS"
        case .socks: return "SOCKS"
        case .pac: return "PAC"
        case .auto: return "自动发现"
        }
    }

    /// Detail-row form: `HTTP 127.0.0.1:7890`, `PAC <url>`, …
    var detailText: String {
        switch kind {
        case .pac:
            return host.map { "PAC \($0)" } ?? "PAC"
        case .auto:
            return "自动发现"
        case .http, .https, .socks:
            return "\(typeLabel) \(displayText)"
        }
    }
}

enum BatteryPowerFlow: Sendable {
    case charging
    case discharging
    case idle
}

struct BatterySnapshot: Sendable {
    var percentage: Int = 0
    var isCharging: Bool = false
    var isPluggedIn: Bool = false
    var timeRemainingMinutes: Int?
    var cycleCount: Int?
    var healthPercent: Int?
    var watts: Double?
    /// Sign of the instantaneous current, so the UI can say whether the watt
    /// reading is power going into the battery or coming out of it.
    var powerFlow: BatteryPowerFlow = .idle
    /// Negotiated adapter wattage from `AdapterDetails` (e.g. 60 W), not the
    /// adapter's label or the live wall draw. Nil when unplugged.
    var adapterWatts: Int?

    var powerText: String? {
        guard let watts else { return nil }
        switch powerFlow {
        case .charging:
            return String(format: "充电 %.1f W", watts)
        case .discharging:
            return String(format: "放电 %.1f W", watts)
        case .idle:
            return String(format: "%.1f W", watts)
        }
    }
}

struct DiskSnapshot: Sendable {
    var total: UInt64 = 0
    var free: UInt64 = 0
    var used: UInt64 = 0
    var readBytesPerSecond: Double = 0
    var writeBytesPerSecond: Double = 0
    var totalRead: UInt64 = 0
    var totalWritten: UInt64 = 0
}

struct FanInfo: Sendable, Identifiable {
    var id: Int { index }
    var index: Int
    var actualRPM: Int
    var minRPM: Int
    var maxRPM: Int
    var targetRPM: Int?
    var isManual: Bool
}

struct TemperatureReading: Sendable, Identifiable {
    var id: String { key }
    var key: String
    var celsius: Double
}

struct SensorSnapshot: Sendable {
    var available: Bool = false
    var fans: [FanInfo] = []
    var temperatures: [TemperatureReading] = []
    var cpuTemperature: Double?
    var batteryTemperature: Double?
    var smcKeyCount: Int?
    /// ACPI firmware fan devices (PNP0C0B) found in the IORegistry. These are
    /// not controllable through AppleSMC; shown for diagnosis only.
    var acpiFanDevices: Int = 0
}

enum FanMode: String, CaseIterable, Identifiable, Sendable {
    case auto
    case manual
    case curve

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "自动"
        case .manual: return "手动"
        case .curve: return "曲线"
        }
    }
}

struct FanCurvePoint: Identifiable, Equatable, Sendable {
    let id: UUID
    var temperature: Double
    var rpm: Double

    init(id: UUID = UUID(), temperature: Double, rpm: Double) {
        self.id = id
        self.temperature = temperature
        self.rpm = rpm
    }

    static let defaults: [FanCurvePoint] = [
        FanCurvePoint(temperature: 55, rpm: 1200),
        FanCurvePoint(temperature: 75, rpm: 3000),
        FanCurvePoint(temperature: 90, rpm: 5500)
    ]
}

struct TopProcess: Identifiable, Sendable {
    var id: Int32 { pid }
    var pid: Int32
    var uid: UInt32
    var startTime: UInt64
    var name: String
    var footprint: UInt64
    var cpuPercent: Double

    var isTerminable: Bool {
        uid == UInt32(getuid()) && pid != getpid()
    }
}

enum PopoverTab: String, CaseIterable, Identifiable, Sendable {
    case overview
    case cpu
    case memory
    case network
    case energy
    case disk

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "概览"
        case .cpu: return "CPU"
        case .memory: return "内存"
        case .network: return "网络"
        case .energy: return "能耗"
        case .disk: return "磁盘"
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .cpu: return "cpu"
        case .memory: return "memorychip"
        case .network: return "network"
        case .energy: return "bolt.batteryblock"
        case .disk: return "internaldrive"
        }
    }
}

enum ProcessSort: String, CaseIterable, Identifiable, Sendable {
    case memory
    case cpu

    var id: String { rawValue }
    var title: String { self == .memory ? "内存" : "CPU" }
}

struct MetricsSnapshot: Sendable {
    var cpu: CPUSnapshot = CPUSnapshot()
    var memory: MemorySnapshot = MemorySnapshot()
    var network: NetworkSnapshot = NetworkSnapshot()
    var battery: BatterySnapshot?
    var disk: DiskSnapshot = DiskSnapshot()
    var sensors: SensorSnapshot = SensorSnapshot()
    var processes: [TopProcess] = []
    /// Distinguishes "process sampling has not run yet" from "it ran and
    /// returned an empty list" (for example when every process belongs to
    /// another user).
    var hasProcessSample: Bool = false
    var timestamp: Date = Date()

    static let empty = MetricsSnapshot()
}
