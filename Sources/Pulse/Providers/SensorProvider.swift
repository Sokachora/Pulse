import Foundation
import IOKit

/// Counts ACPI fan devices (PNP0C0B, usually named FAN0...) in the IORegistry.
/// On a Hackintosh, VirtualSMC/SMCSuperIO may leave `FNum = 0` even though the
/// firmware declares these devices; they are visible but not exposed through
/// AppleSMC and are not writable by Pulse.
enum ACPIFanProbe {
    static let deviceNames: [String] = {
        var names: [String] = []
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("IOACPIPlatformDevice"),
            &iterator
        ) == KERN_SUCCESS else {
            return names
        }
        defer { IOObjectRelease(iterator) }

        var service = IOIteratorNext(iterator)
        while service != 0 {
            var buffer = [CChar](repeating: 0, count: 128)
            let result = buffer.withUnsafeMutableBufferPointer { pointer -> kern_return_t in
                guard let base = pointer.baseAddress else { return KERN_FAILURE }
                return IORegistryEntryGetName(service, base)
            }

            if result == KERN_SUCCESS {
                let name = String(cString: buffer)
                if name.hasPrefix("FAN"), name.dropFirst(3).allSatisfy({ $0.isNumber }) {
                    names.append(name)
                }
            }

            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }

        return names.sorted()
    }()
}

final class SensorProvider {
    private let smc: SMCConnection?
    private var temperatureKeys: [String] = []
    private var fanCount: Int = 0
    private var fanLimits: [Int: (min: Int, max: Int)] = [:]
    private var discoveredKeyCount: Int?
    private var didDiscover = false
    private var lastDiscoveryAttempt: Date?

    init() {
        self.smc = SMCConnection()
    }

    func sample() -> SensorSnapshot {
        var snapshot = SensorSnapshot()
        guard let smc else { return snapshot }

        snapshot.available = true
        if !didDiscover {
            let now = Date()
            // If SMC was not ready at launch, retry once a minute instead of
            // enumerating every key on every sample.
            if lastDiscoveryAttempt == nil
                || now.timeIntervalSince(lastDiscoveryAttempt ?? .distantPast) >= 60 {
                lastDiscoveryAttempt = now
                discover(smc)
                didDiscover = !temperatureKeys.isEmpty || fanCount > 0
            }
        }

        snapshot.smcKeyCount = discoveredKeyCount ?? smc.keyCount()
        snapshot.acpiFanDevices = ACPIFanProbe.deviceNames.count
        snapshot.fans = readFans(smc)
        snapshot.temperatures = readTemperatures(smc)
        snapshot.cpuTemperature = cpuTemperature(from: snapshot.temperatures)
        snapshot.batteryTemperature = snapshot.temperatures
            .filter { SMCKeyMap.batteryTemperatureCandidates.contains($0.key) }
            .map(\.celsius)
            .max()

        return snapshot
    }

    private func discover(_ smc: SMCConnection) {
        fanCount = smc.read("FNum")?.intValue ?? 0
        discoveredKeyCount = smc.keyCount()
        temperatureKeys = discoverTemperatureKeys(smc)
    }

    /// Curated keys first so CPU sensors always have priority, then everything
    /// named T* that returns a plausible Celsius value. Lowercase duplicates
    /// (TC0p next to TC0P) are dropped when the uppercase variant exists.
    private func discoverTemperatureKeys(_ smc: SMCConnection) -> [String] {
        var ordered: [String] = []
        var seen = Set<String>()

        for key in SMCKeyMap.temperatureCandidates where seen.insert(key).inserted {
            ordered.append(key)
        }

        let allKeys = smc.allKeys()
        let allKeySet = Set(allKeys)
        for key in allKeys where key.hasPrefix("T") {
            if key != key.uppercased(), allKeySet.contains(key.uppercased()) {
                continue
            }
            if seen.insert(key).inserted {
                ordered.append(key)
            }
        }

        var readable: [String] = []
        readable.reserveCapacity(min(ordered.count, 24))

        for key in ordered {
            guard readable.count < 24 else { break }
            guard let value = smc.read(key), let temperature = value.temperature else { continue }
            guard temperature > 1, temperature < 130 else { continue }
            readable.append(key)
        }

        return readable
    }

    private func cpuTemperature(from readings: [TemperatureReading]) -> Double? {
        let curated = readings
            .filter { SMCKeyMap.cpuTemperatureCandidates.contains($0.key) }
            .map(\.celsius)
        if let maximum = curated.max() {
            return maximum
        }

        let prefixed = readings
            .filter { reading in
                guard !SMCKeyMap.batteryTemperatureCandidates.contains(reading.key) else { return false }
                return reading.key.hasPrefix("TC") || reading.key.hasPrefix("Tp")
            }
            .map(\.celsius)
        if let maximum = prefixed.max() {
            return maximum
        }

        return readings
            .filter { !SMCKeyMap.batteryTemperatureCandidates.contains($0.key) }
            .map(\.celsius)
            .max()
    }

    private func readFans(_ smc: SMCConnection) -> [FanInfo] {
        guard fanCount > 0 else { return [] }
        var fans: [FanInfo] = []
        fans.reserveCapacity(min(fanCount, 8))

        for index in 0..<min(fanCount, 8) {
            let actual = smc.read("F\(index)Ac")?.intValue ?? 0

            let minimum: Int
            let maximum: Int
            if let cached = fanLimits[index] {
                minimum = cached.min
                maximum = cached.max
            } else {
                minimum = smc.read("F\(index)Mn")?.intValue ?? 0
                maximum = smc.read("F\(index)Mx")?.intValue ?? 0
                if maximum > 0 {
                    fanLimits[index] = (min: minimum, max: maximum)
                }
            }

            let target = smc.read("F\(index)Tg")?.intValue
            let mode = smc.read("F\(index)Md")?.intValue ?? 0
            fans.append(
                FanInfo(
                    index: index,
                    actualRPM: actual,
                    minRPM: minimum,
                    maxRPM: maximum,
                    targetRPM: target,
                    isManual: mode == 1
                )
            )
        }
        return fans
    }

    private func readTemperatures(_ smc: SMCConnection) -> [TemperatureReading] {
        temperatureKeys.compactMap { key in
            guard let value = smc.read(key), let temperature = value.temperature else { return nil }
            return TemperatureReading(key: key, celsius: temperature)
        }
        .sorted { $0.celsius > $1.celsius }
    }
}
