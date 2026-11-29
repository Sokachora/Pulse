import Foundation
import IOKit

// Mirror of SMCKeyData_t. The struct must be exactly 80 bytes.
// Note: Swift drops tail padding from tuples, so keyInfo is spelled out field
// by field with explicit padding. Do not collapse it back into a tuple.
typealias SMCBytes = (
    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8
)

struct SMCVersion {
    var major: UInt8 = 0
    var minor: UInt8 = 0
    var build: UInt8 = 0
    var reserved: UInt8 = 0
    var release: UInt16 = 0
}

struct SMCPLimitData {
    var version: UInt16 = 0
    var length: UInt16 = 0
    var cpuPLimit: UInt32 = 0
    var gpuPLimit: UInt32 = 0
    var memPLimit: UInt32 = 0
}

struct SMCKeyInfo {
    var dataSize: UInt32 = 0
    var dataType: UInt32 = 0
    var attributes: UInt8 = 0
    var padding: (UInt8, UInt8, UInt8) = (0, 0, 0)
}

struct SMCKeyData {
    var key: UInt32 = 0
    var vers = SMCVersion()
    var pLimitData = SMCPLimitData()
    var keyInfo = SMCKeyInfo()
    var result: UInt8 = 0
    var status: UInt8 = 0
    var data8: UInt8 = 0
    var data32: UInt32 = 0
    var bytes: SMCBytes = (
        0, 0, 0, 0, 0, 0, 0, 0,
        0, 0, 0, 0, 0, 0, 0, 0,
        0, 0, 0, 0, 0, 0, 0, 0,
        0, 0, 0, 0, 0, 0, 0, 0
    )
}

struct SMCValue {
    let key: String
    let dataType: String
    let bytes: [UInt8]

    var rawNumber: Double? {
        switch dataType {
        case "ui8 ":
            guard let first = bytes.first else { return nil }
            return Double(first)

        case "ui16":
            guard bytes.count >= 2 else { return nil }
            return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1]))

        case "ui32":
            guard bytes.count >= 4 else { return nil }
            let value = (UInt32(bytes[0]) << 24)
                | (UInt32(bytes[1]) << 16)
                | (UInt32(bytes[2]) << 8)
                | UInt32(bytes[3])
            return Double(value)

        case "sp78":
            guard bytes.count >= 2 else { return nil }
            let raw = Int16(bitPattern: UInt16(bytes[0]) << 8 | UInt16(bytes[1]))
            return Double(raw) / 256.0

        case "fpe2":
            guard bytes.count >= 2 else { return nil }
            let raw = UInt16(bytes[0]) << 8 | UInt16(bytes[1])
            return Double(raw) / 4.0

        case "flt ":
            return floatValue()

        default:
            return nil
        }
    }

    var intValue: Int? {
        // 9e18 is comfortably inside Int64 while Double(Int.max) actually
        // rounds up to 2^63, which would trap the conversion.
        guard let rawNumber, rawNumber.isFinite,
              rawNumber > -9.0e18, rawNumber < 9.0e18
        else { return nil }
        return Int(rawNumber.rounded())
    }

    var temperature: Double? {
        guard dataType == "flt " || dataType == "sp78" else { return nil }
        guard let value = rawNumber, value.isFinite, value > 0, value < 150 else { return nil }
        return value
    }

    var displayValue: String {
        if let number = rawNumber, number.isFinite {
            return String(format: "%.2f", number)
        }
        return bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    private func floatValue() -> Double? {
        guard bytes.count >= 4 else { return nil }

        // AppleSMC stores `flt ` in little-endian byte order on both Intel and
        // Apple Silicon. Decoding deterministically avoids the old heuristic,
        // which could silently swap a plausible fan RPM for a denormal.
        let bits = UInt32(bytes[0])
            | (UInt32(bytes[1]) << 8)
            | (UInt32(bytes[2]) << 16)
            | (UInt32(bytes[3]) << 24)
        let value = Float(bitPattern: bits)
        return value.isFinite ? Double(value) : nil
    }
}

final class SMCConnection {
    private var connection: io_connect_t = 0
    private let kernelIndexSMC: UInt32 = 2
    private let commandReadBytes: UInt8 = 5
    private let commandReadKeyAt: UInt8 = 8
    private let commandReadKeyInfo: UInt8 = 9
    private var keyInfoCache: [String: (size: Int, type: String)] = [:]

    static var layoutIsValid: Bool {
        MemoryLayout<SMCKeyData>.stride == 80
            && (MemoryLayout<SMCKeyData>.offset(of: \.result) ?? -1) == 40
            && (MemoryLayout<SMCKeyData>.offset(of: \.bytes) ?? -1) == 48
    }

    init?() {
        guard Self.layoutIsValid else { return nil }

        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("AppleSMC")
        )
        guard service != 0 else { return nil }
        defer { _ = IOObjectRelease(service) }

        var opened: io_connect_t = 0
        let result = IOServiceOpen(service, mach_task_self_, 0, &opened)
        guard result == KERN_SUCCESS else { return nil }
        connection = opened
    }

    deinit {
        if connection != 0 {
            _ = IOServiceClose(connection)
        }
    }

    func keyCount() -> Int? {
        read("#KEY")?.intValue
    }

    /// SMC exposes the key name at a numeric index through command 8. Reading
    /// the whole map once lets the sensor provider find temperature keys that
    /// are not in the static candidate table (models differ a lot).
    func key(at index: Int) -> String? {
        guard index >= 0, index <= Int(UInt32.max) else { return nil }

        var input = SMCKeyData()
        input.data8 = commandReadKeyAt
        input.data32 = UInt32(index)

        var output = SMCKeyData()
        var size = MemoryLayout<SMCKeyData>.stride
        let result = IOConnectCallStructMethod(
            connection,
            kernelIndexSMC,
            &input,
            MemoryLayout<SMCKeyData>.stride,
            &output,
            &size
        )
        guard result == KERN_SUCCESS, output.result == 0 else { return nil }

        let key = Self.fourCharacterString(output.key)
        guard key.utf8.count == 4,
              key.utf8.allSatisfy({ $0 >= 0x20 && $0 <= 0x7E })
        else {
            return nil
        }
        return key
    }

    func allKeys(limit: Int = 1024) -> [String] {
        guard let count = keyCount(), count > 0 else { return [] }

        var keys: [String] = []
        keys.reserveCapacity(min(count, limit))
        for index in 0..<min(count, limit) {
            if let key = key(at: index) {
                keys.append(key)
            }
        }
        return keys
    }

    func read(_ key: String) -> SMCValue? {
        guard let keyCode = Self.fourCharacterCode(key) else { return nil }

        let dataSize: Int
        let dataType: String

        if let cached = keyInfoCache[key] {
            dataSize = cached.size
            dataType = cached.type
        } else {
            var keyInfoInput = SMCKeyData()
            keyInfoInput.key = keyCode
            keyInfoInput.data8 = commandReadKeyInfo

            var keyInfoOutput = SMCKeyData()
            var keyInfoSize = MemoryLayout<SMCKeyData>.stride
            let infoResult = IOConnectCallStructMethod(
                connection,
                kernelIndexSMC,
                &keyInfoInput,
                MemoryLayout<SMCKeyData>.stride,
                &keyInfoOutput,
                &keyInfoSize
            )
            guard infoResult == KERN_SUCCESS, keyInfoOutput.result == 0 else { return nil }

            let size = Int(keyInfoOutput.keyInfo.dataSize)
            guard size > 0, size <= 32 else { return nil }

            dataSize = size
            dataType = Self.fourCharacterString(keyInfoOutput.keyInfo.dataType)
            keyInfoCache[key] = (size: dataSize, type: dataType)
        }

        var readInput = SMCKeyData()
        readInput.key = keyCode
        readInput.data8 = commandReadBytes
        readInput.keyInfo.dataSize = UInt32(dataSize)

        var readOutput = SMCKeyData()
        var readSize = MemoryLayout<SMCKeyData>.stride
        let result = IOConnectCallStructMethod(
            connection,
            kernelIndexSMC,
            &readInput,
            MemoryLayout<SMCKeyData>.stride,
            &readOutput,
            &readSize
        )
        guard result == KERN_SUCCESS, readOutput.result == 0 else { return nil }

        let bytes = withUnsafeBytes(of: readOutput.bytes) { raw in
            Array(raw.prefix(dataSize))
        }
        return SMCValue(key: key, dataType: dataType, bytes: bytes)
    }

    private static func fourCharacterCode(_ key: String) -> UInt32? {
        let bytes = Array(key.utf8)
        guard bytes.count == 4 else { return nil }
        return bytes.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    }

    private static func fourCharacterString(_ value: UInt32) -> String {
        let bytes: [UInt8] = [
            UInt8((value >> 24) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8(value & 0xFF)
        ]
        return String(bytes: bytes, encoding: .ascii) ?? "????"
    }
}
