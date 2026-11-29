import Darwin
import Foundation
import SystemConfiguration

final class NetworkProvider {
    private struct InterfaceCounters {
        var received: UInt64
        var sent: UInt64
    }

    // Per-interface deltas avoid two classes of bugs the old aggregate had:
    // a disappearing interface (Wi-Fi off, VPN down) underflowing the global
    // counter, and VPN traffic being counted twice on utun + physical.
    private var previousCounters: [String: InterfaceCounters] = [:]
    private var previousTime: Date?

    func sample() -> NetworkSnapshot {
        var snapshot = NetworkSnapshot()
        guard let counters = readInterfaceCounters() else { return snapshot }

        var totalIn: UInt64 = 0
        var totalOut: UInt64 = 0
        for interface in counters.values {
            totalIn &+= interface.received
            totalOut &+= interface.sent
        }
        snapshot.totalDown = totalIn
        snapshot.totalUp = totalOut

        let now = Date()
        defer {
            previousCounters = counters
            previousTime = now
        }

        var primaryName = primaryInterfaceByLifetime(counters)

        if let previousTime {
            let elapsed = now.timeIntervalSince(previousTime)
            if elapsed > 0.05 && elapsed < 30 {
                var down: UInt64 = 0
                var up: UInt64 = 0
                var primaryTraffic: UInt64 = 0
                var busiestName: String?

                for (name, current) in counters {
                    let previous = previousCounters[name] ?? current
                    let deltaIn = current.received >= previous.received
                        ? current.received - previous.received
                        : 0
                    let deltaOut = current.sent >= previous.sent
                        ? current.sent - previous.sent
                        : 0

                    down &+= deltaIn
                    up &+= deltaOut

                    let traffic = deltaIn &+ deltaOut
                    if traffic > primaryTraffic {
                        primaryTraffic = traffic
                        busiestName = name
                    }
                }

                snapshot.downBytesPerSecond = Double(down) / elapsed
                snapshot.upBytesPerSecond = Double(up) / elapsed
                if let busiestName {
                    primaryName = busiestName
                }
            }
        }

        snapshot.primaryInterface = primaryName

        let addresses = readIPv4Addresses(primary: primaryName)
        snapshot.ipv4Address = addresses.primary
        snapshot.isVPN = addresses.hasVPN

        snapshot.proxyConfiguration = ProxyReader.read()
        applyDevelopmentOverrides(to: &snapshot)
        return snapshot
    }

    /// Connection hints for the overview card. Only addresses of up interfaces
    /// with a routable IPv4 are considered, so link-local utun or stale DHCP
    /// entries do not flip the indicator.
    private func readIPv4Addresses(
        primary: String
    ) -> (primary: String?, hasVPN: Bool) {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let start = first else { return (nil, false) }
        defer { freeifaddrs(first) }

        var primaryAddress: String?
        var hasVPN = false

        for entry in sequence(first: start, next: { $0.pointee.ifa_next }) {
            let interface = entry.pointee
            guard let address = interface.ifa_addr,
                  address.pointee.sa_family == UInt8(AF_INET) else { continue }

            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let result = getnameinfo(
                address,
                socklen_t(address.pointee.sa_len),
                &host,
                socklen_t(host.count),
                nil,
                0,
                NI_NUMERICHOST
            )
            guard result == 0 else { continue }

            let ip = String(cString: host)
            guard !ip.isEmpty,
                  !ip.hasPrefix("127."),
                  !ip.hasPrefix("169.254.") else { continue }

            let name = String(cString: interface.ifa_name)
            if name == primary {
                primaryAddress = ip
            }
            if name.hasPrefix("utun") || name.hasPrefix("ipsec") {
                hasVPN = true
            }
        }

        return (primaryAddress, hasVPN)
    }

    /// Development hook for layout checks when no real proxy is configured:
    /// PULSE_FAKE_PROXY=127.0.0.1:7890 PULSE_FAKE_VPN=1
    private func applyDevelopmentOverrides(to snapshot: inout NetworkSnapshot) {
        let environment = ProcessInfo.processInfo.environment
        if let raw = environment["PULSE_FAKE_PROXY"], !raw.isEmpty {
            let parts = raw.split(separator: ":")
            if let host = parts.first.map(String.init), !host.isEmpty {
                let port = parts.count > 1 ? Int(parts[1]) : nil
                snapshot.proxyConfiguration = ProxyConfiguration(
                    http: ProxyEndpoint(host: host, port: port)
                )
            }
        }
        if environment["PULSE_FAKE_VPN"] == "1" {
            snapshot.isVPN = true
        }
    }

    private func primaryInterfaceByLifetime(_ counters: [String: InterfaceCounters]) -> String {
        var bestName = "—"
        var bestTraffic: UInt64 = 0
        for (name, interface) in counters {
            let traffic = interface.received &+ interface.sent
            if traffic > bestTraffic {
                bestTraffic = traffic
                bestName = name
            }
        }
        return bestName
    }

    private func readInterfaceCounters() -> [String: InterfaceCounters]? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0

        let first = mib.withUnsafeMutableBufferPointer { buffer in
            sysctl(buffer.baseAddress, u_int(buffer.count), nil, &length, nil, 0)
        }
        guard first == 0, length > 0 else { return nil }

        var buffer = [UInt8](repeating: 0, count: length)
        let second = buffer.withUnsafeMutableBytes { raw in
            mib.withUnsafeMutableBufferPointer { mibBuffer in
                sysctl(mibBuffer.baseAddress, u_int(mibBuffer.count), raw.baseAddress, &length, nil, 0)
            }
        }
        guard second == 0 else { return nil }

        var counters: [String: InterfaceCounters] = [:]

        buffer.withUnsafeBytes { raw in
            var offset = 0
            while offset + MemoryLayout<if_msghdr2>.size <= length {
                let message = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                let messageLength = Int(message.ifm_msglen)
                guard messageLength > 0, offset + messageLength <= length else { break }

                if Int32(message.ifm_type) == RTM_IFINFO2 {
                    let flags = message.ifm_flags
                    let isUp = (flags & IFF_UP) != 0
                    let isLoopback = (flags & IFF_LOOPBACK) != 0

                    if isUp && !isLoopback {
                        var name = interfaceName(
                            raw: raw,
                            messageOffset: offset,
                            messageLength: messageLength,
                            addressFlags: message.ifm_addrs
                        )
                        if name == "—" {
                            name = "if\(message.ifm_index)"
                        }

                        if isIncluded(name) {
                            counters[name] = InterfaceCounters(
                                received: message.ifm_data.ifi_ibytes,
                                sent: message.ifm_data.ifi_obytes
                            )
                        }
                    }
                }

                offset += messageLength
            }
        }

        return counters.isEmpty ? nil : counters
    }

    /// VPN, AirDrop and low-latency helper interfaces either duplicate traffic
    /// that already crossed a physical interface or are irrelevant here.
    private func isIncluded(_ name: String) -> Bool {
        let excluded = ["lo", "utun", "ipsec", "awdl", "llw", "gif", "stf", "anpi", "ap1"]
        for prefix in excluded where name.hasPrefix(prefix) {
            return false
        }
        return true
    }

    private func interfaceName(
        raw: UnsafeRawBufferPointer,
        messageOffset: Int,
        messageLength: Int,
        addressFlags: Int32
    ) -> String {
        guard (addressFlags & RTA_IFP) != 0 else { return "—" }

        let headerSize = MemoryLayout<if_msghdr2>.size
        let sockaddrOffset = messageOffset + headerSize
        guard sockaddrOffset + MemoryLayout<sockaddr_dl>.size <= messageOffset + messageLength else {
            return "—"
        }

        let link = raw.loadUnaligned(fromByteOffset: sockaddrOffset, as: sockaddr_dl.self)
        let nameLength = Int(link.sdl_nlen)
        guard nameLength > 0, nameLength <= 12 else { return "—" }

        var data = link.sdl_data
        return withUnsafeBytes(of: &data) { bytes in
            String(bytes: bytes.prefix(nameLength), encoding: .utf8) ?? "—"
        }
    }
}

/// Reads the effective proxy settings for the active network service. SOCKS is
/// preferred over HTTPS/HTTP because proxy clients such as Clash enable the
/// same tunnel through all three; the SOCKS endpoint is the most direct.
enum ProxyReader {
    static func read() -> ProxyConfiguration? {
        guard let proxies = SCDynamicStoreCopyProxies(nil) as? [String: Any] else {
            return nil
        }
        return configuration(from: proxies)
    }

    static func configuration(from proxies: [String: Any]) -> ProxyConfiguration? {
        func isOn(_ key: String) -> Bool {
            if let number = proxies[key] as? NSNumber { return number.boolValue }
            return proxies[key] as? Bool ?? false
        }
        func text(_ key: String) -> String? {
            guard let value = proxies[key] as? String, !value.isEmpty else { return nil }
            return value
        }
        func port(_ key: String) -> Int? {
            if let number = proxies[key] as? NSNumber { return number.intValue }
            if let value = proxies[key] as? String { return Int(value) }
            return nil
        }
        func endpoint(enable: String, host: String, port portKey: String) -> ProxyEndpoint? {
            guard isOn(enable), let host = text(host) else { return nil }
            return ProxyEndpoint(host: host, port: port(portKey))
        }

        let configuration = ProxyConfiguration(
            http: endpoint(
                enable: kSCPropNetProxiesHTTPEnable as String,
                host: kSCPropNetProxiesHTTPProxy as String,
                port: kSCPropNetProxiesHTTPPort as String
            ),
            https: endpoint(
                enable: kSCPropNetProxiesHTTPSEnable as String,
                host: kSCPropNetProxiesHTTPSProxy as String,
                port: kSCPropNetProxiesHTTPSPort as String
            ),
            socks: endpoint(
                enable: kSCPropNetProxiesSOCKSEnable as String,
                host: kSCPropNetProxiesSOCKSProxy as String,
                port: kSCPropNetProxiesSOCKSPort as String
            ),
            pacURL: isOn(kSCPropNetProxiesProxyAutoConfigEnable as String)
                ? (text(kSCPropNetProxiesProxyAutoConfigURLString as String) ?? "")
                : nil,
            autoDiscovery: isOn(kSCPropNetProxiesProxyAutoDiscoveryEnable as String)
        )
        return configuration.isEnabled ? configuration : nil
    }

    static func summary(from proxies: [String: Any]) -> ProxySummary? {
        configuration(from: proxies)?.summary
    }
}
