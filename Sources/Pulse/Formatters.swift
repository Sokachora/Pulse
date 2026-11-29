import Foundation
import SystemConfiguration

enum Format {
    private static let numberFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        return formatter
    }()

    static func bytes(_ value: UInt64) -> String {
        guard value > 0 else { return "0 B" }
        return ByteCountFormatter.string(fromByteCount: Int64(clamping: value), countStyle: .memory)
    }

    static func bytes(_ value: Double) -> String {
        guard value.isFinite else { return "—" }
        let clamped = min(max(0, value), 9.0e18)
        guard clamped >= 1 else { return "0 B" }
        return ByteCountFormatter.string(
            fromByteCount: Int64(clamped.rounded()),
            countStyle: .memory
        )
    }

    static func rate(_ bytesPerSecond: Double) -> String {
        "\(bytes(bytesPerSecond))/s"
    }

    /// Short form for the menu bar: 0, 12K, 1.4M. Uses the same 1024-based
    /// units as ByteCountFormatter(.memory) elsewhere in the UI.
    static func compactRate(_ bytesPerSecond: Double) -> String {
        let value = max(0, bytesPerSecond)
        if value >= 1_048_576 {
            return String(format: "%.1fM", value / 1_048_576)
        }
        if value >= 1_024 {
            return String(format: "%.0fK", value / 1_024)
        }
        return "0"
    }

    static func percent(_ value: Double) -> String {
        String(format: "%.0f%%", min(100, max(0, value)))
    }

    /// Fixed-width percent for the menu bar so the status item does not change
    /// width between 9% and 100%.
    static func paddedPercent(_ value: Double) -> String {
        String(format: "%3.0f%%", min(100, max(0, value)))
    }

    static let pendingPercent = "\u{2007}\u{2007}--"

    /// Right-aligns the compact rate to six figure-space cells. Figure spaces
    /// have the same advance as digits in the menu bar's monospaced font.
    static func paddedCompactRate(_ bytesPerSecond: Double) -> String {
        let raw = compactRate(bytesPerSecond)
        let width = 6
        guard raw.count < width else { return raw }
        return String(repeating: "\u{2007}", count: width - raw.count) + raw
    }

    static func rpm(_ value: Int) -> String {
        numberFormatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    static func temperature(_ value: Double?) -> String {
        guard let value, value.isFinite, value > 0 else { return "—" }
        return String(format: "%.0f°C", value)
    }

    static func memoryPair(used: UInt64, total: UInt64) -> String {
        "\(bytes(used)) / \(bytes(total))"
    }

    static func relativeUpdate(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "等待采样" }
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds <= 1 { return "刚刚更新" }
        return "\(seconds) 秒前更新"
    }

    /// Compact duration for "how much history is there" captions.
    static func durationShort(_ seconds: TimeInterval) -> String {
        let value = max(0, seconds)
        if value < 60 { return "\(Int(value.rounded())) 秒" }
        if value < 3_600 { return "\(Int(value / 60)) 分钟" }
        if value < 86_400 { return "\(Int(value / 3_600)) 小时" }
        return "\(Int(value / 86_400)) 天"
    }

    private static let hardwarePorts: [String: String] = {
        var map: [String: String] = [:]
        guard let interfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else {
            return map
        }

        for interface in interfaces {
            guard let bsdName = SCNetworkInterfaceGetBSDName(interface) as? String,
                  let type = SCNetworkInterfaceGetInterfaceType(interface) as? String
            else { continue }

            if type == (kSCNetworkInterfaceTypeIEEE80211 as String) {
                map[bsdName] = "Wi-Fi"
            } else if type == (kSCNetworkInterfaceTypeEthernet as String) {
                map[bsdName] = "以太网"
            } else if type == (kSCNetworkInterfaceTypeWWAN as String) {
                map[bsdName] = "蜂窝网络"
            }
        }
        return map
    }()

    static func interfaceName(_ raw: String) -> String {
        guard raw != "—", !raw.isEmpty else { return raw }

        if let kind = hardwarePorts[raw] {
            return "\(kind) (\(raw))"
        }
        if raw.hasPrefix("utun") || raw.hasPrefix("ipsec") {
            return "VPN (\(raw))"
        }
        if raw.hasPrefix("ppp") {
            return "PPP (\(raw))"
        }
        if raw.hasPrefix("bridge") {
            return "网桥 (\(raw))"
        }
        return raw
    }

    static func batteryTime(_ minutes: Int?) -> String {
        guard let minutes, minutes > 0 else { return "—" }
        let hours = minutes / 60
        let remainder = minutes % 60
        if hours > 0 { return "\(hours) 小时 \(remainder) 分" }
        return "\(minutes) 分钟"
    }
}
