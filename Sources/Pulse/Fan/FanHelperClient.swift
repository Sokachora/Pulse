import Darwin
import Foundation

struct HelperFanStatus: Sendable {
    struct Fan: Sendable {
        let index: Int
        let rpm: Int
        let minRPM: Int
        let maxRPM: Int
        let isManual: Bool
    }

    let fanCount: Int
    let fans: [Fan]

    var isManual: Bool { fans.contains { $0.isManual } }
    var actualRPM: Int { fans.first?.rpm ?? 0 }
    var minRPM: Int { fans.first?.minRPM ?? 0 }
    var maxRPM: Int { fans.first?.maxRPM ?? 0 }
}

final class FanHelperClient: @unchecked Sendable {
    static let socketPath = "/var/run/com.sokach.pulse.helper.sock"

    func isAvailable() -> Bool {
        status() != nil
    }

    func status() -> HelperFanStatus? {
        guard let response = send("STATUS"), response.hasPrefix("OK") else {
            return nil
        }

        var values: [String: String] = [:]
        for token in response.split(separator: " ").dropFirst() {
            let parts = token.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            values[String(parts[0])] = String(parts[1])
        }

        guard let fanCount = Int(values["fans"] ?? "") else { return nil }

        var fans: [HelperFanStatus.Fan] = []
        fans.reserveCapacity(min(fanCount, 8))
        for index in 0..<min(fanCount, 8) {
            fans.append(
                HelperFanStatus.Fan(
                    index: index,
                    rpm: Int(values["rpm\(index)"] ?? "") ?? 0,
                    minRPM: Int(values["min\(index)"] ?? "") ?? 0,
                    maxRPM: Int(values["max\(index)"] ?? "") ?? 0,
                    isManual: values["mode\(index)"] == "manual"
                )
            )
        }

        return HelperFanStatus(fanCount: fanCount, fans: fans)
    }

    func setMode(fan: Int, manual: Bool) -> Bool {
        guard let response = send("SETMODE \(fan) \(manual ? 1 : 0)") else {
            return false
        }
        return response.hasPrefix("OK")
    }

    enum FanWriteResult: Sendable {
        case success
        case rateLimited
        case failure
    }

    func setRPM(fan: Int, rpm: Int) -> FanWriteResult {
        guard let response = send("SETRPM \(fan) \(rpm)") else {
            return .failure
        }
        if response.hasPrefix("OK") {
            return .success
        }
        if response.hasPrefix("ERR rate") {
            return .rateLimited
        }
        return .failure
    }

    func restoreAuto() -> Bool {
        guard let response = send("AUTO") else { return false }
        return response.hasPrefix("OK")
    }

    func heartbeat() {
        _ = send("HEARTBEAT")
    }

    private func send(_ command: String) -> String? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        // The helper is local and normally answers in <5 ms. This ceiling
        // bounds a main-thread stall if it is hung, while leaving enough room
        // for a slow SMC write under load.
        var timeout = timeval(tv_sec: 0, tv_usec: 100_000)
        withUnsafePointer(to: &timeout) { pointer in
            _ = setsockopt(
                fd,
                SOL_SOCKET,
                SO_RCVTIMEO,
                UnsafeRawPointer(pointer),
                socklen_t(MemoryLayout<timeval>.size)
            )
            _ = setsockopt(
                fd,
                SOL_SOCKET,
                SO_SNDTIMEO,
                UnsafeRawPointer(pointer),
                socklen_t(MemoryLayout<timeval>.size)
            )
        }

        // A helper restart between connect and write must not kill the app
        // with SIGPIPE.
        var noSIGPIPE: Int32 = 1
        _ = setsockopt(
            fd,
            SOL_SOCKET,
            SO_NOSIGPIPE,
            &noSIGPIPE,
            socklen_t(MemoryLayout<Int32>.size)
        )

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)

        let maxPath = MemoryLayout.size(ofValue: address.sun_path)
        guard Self.socketPath.utf8.count < maxPath else { return nil }

        Self.socketPath.withCString { source in
            withUnsafeMutablePointer(to: &address.sun_path) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: maxPath) { destination in
                    _ = strlcpy(destination, source, maxPath)
                }
            }
        }

        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                connect(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else { return nil }

        let payload = Array((command + "\n").utf8)
        let written = payload.withUnsafeBytes { raw in
            write(fd, raw.baseAddress, raw.count)
        }
        guard written == payload.count else { return nil }

        var buffer = [UInt8](repeating: 0, count: 2048)
        var total = 0
        while total < buffer.count {
            let count = buffer.withUnsafeMutableBytes { raw -> Int in
                read(fd, raw.baseAddress!.advanced(by: total), raw.count - total)
            }
            if count < 0 {
                if errno == EINTR { continue }
                break
            }
            if count == 0 { break }
            total += count
            if buffer[0..<total].contains(0x0A) { break }
        }
        guard total > 0 else { return nil }

        return String(bytes: buffer.prefix(total), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
