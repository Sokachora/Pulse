import Darwin
import Foundation

enum SystemInfo {
    static var isAppleSilicon: Bool {
        #if arch(arm64)
        return true
        #else
        return false
        #endif
    }

    static var model: String {
        sysctlString("hw.model") ?? "Mac"
    }

    static var chip: String {
        sysctlString("machdep.cpu.brand_string") ?? model
    }

    static var operatingSystem: String {
        ProcessInfo.processInfo.operatingSystemVersionString
    }

    static var physicalMemory: UInt64 {
        ProcessInfo.processInfo.physicalMemory
    }

    static var logicalCPUCount: Int {
        sysctlInt("hw.logicalcpu") ?? ProcessInfo.processInfo.activeProcessorCount
    }

    static var performanceCores: Int {
        sysctlInt("hw.perflevel0.logicalcpu") ?? 0
    }

    static var efficiencyCores: Int {
        sysctlInt("hw.perflevel1.logicalcpu") ?? 0
    }

    static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }

        var buffer = [UInt8](repeating: 0, count: size)
        let result = buffer.withUnsafeMutableBytes { raw -> Int32 in
            sysctlbyname(name, raw.baseAddress, &size, nil, 0)
        }
        guard result == 0 else { return nil }

        let bytes = buffer.prefix { $0 != 0 }
        return String(bytes: bytes, encoding: .utf8)
    }

    static func sysctlInt(_ name: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return Int(value)
    }

    static func sysctlUInt64(_ name: String) -> UInt64? {
        var value: UInt64 = 0
        var size = MemoryLayout<UInt64>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return value
    }
}
