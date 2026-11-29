import Foundation
import IOKit
import IOKit.ps

final class BatteryProvider {
    private var cachedInfo: (cycles: Int?, health: Int?)?
    private var cachedInfoDate: Date?
    private var cachedAdapterWatts: (watts: Int?, date: Date)?

    func sample() -> BatterySnapshot? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
        else {
            return nil
        }

        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(blob, source)?
                .takeUnretainedValue() as? [String: Any]
            else {
                continue
            }

            let type = description[kIOPSTypeKey as String] as? String
            guard type == (kIOPSInternalBatteryType as String) else { continue }

            guard let current = (description[kIOPSCurrentCapacityKey as String] as? NSNumber)?.intValue,
                  let maximum = (description[kIOPSMaxCapacityKey as String] as? NSNumber)?.intValue
            else {
                continue
            }

            let percentage = maximum > 0
                ? Int((Double(current) / Double(maximum) * 100).rounded())
                : 0
            let charging = (description[kIOPSIsChargingKey as String] as? NSNumber)?.boolValue ?? false
            let state = description[kIOPSPowerSourceStateKey as String] as? String
            let pluggedIn = state == (kIOPSACPowerValue as String)

            let timeKey = charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey
            let rawMinutes = (description[timeKey as String] as? NSNumber)?.intValue
            let minutes = rawMinutes.flatMap { $0 > 0 ? $0 : nil }

            let batteryInfo = readBatteryInfo()
            let power = readPower(
                description,
                isCharging: charging,
                isPluggedIn: pluggedIn
            )

            return BatterySnapshot(
                percentage: min(100, max(0, percentage)),
                isCharging: charging,
                isPluggedIn: pluggedIn,
                timeRemainingMinutes: minutes,
                cycleCount: batteryInfo.cycles,
                healthPercent: batteryInfo.health,
                watts: power?.watts,
                powerFlow: power?.flow ?? .idle,
                adapterWatts: readAdapterWatts(isPluggedIn: pluggedIn)
            )
        }

        return nil
    }

    private func readPower(
        _ description: [String: Any],
        isCharging: Bool,
        isPluggedIn: Bool
    ) -> (watts: Double, flow: BatteryPowerFlow)? {
        // IOPS reports voltage in mV and current in mA (signed: negative while
        // discharging), so their product is microwatts.
        if let voltage = (description[kIOPSVoltageKey as String] as? NSNumber)?.doubleValue,
           let current = (description[kIOPSCurrentKey as String] as? NSNumber)?.doubleValue,
           voltage > 0 {
            let watts = abs(current * voltage) / 1_000_000
            if watts.isFinite, watts >= 0.5, watts < 500 {
                return (
                    watts,
                    flow(
                        isCharging: isCharging,
                        isPluggedIn: isPluggedIn,
                        current: current
                    )
                )
            }
        }

        // Some Intel machines omit Voltage/Current from the IOPS dictionary but
        // still expose them on AppleSmartBattery.
        return readRegistryPower(isCharging: isCharging, isPluggedIn: isPluggedIn)
    }

    private func readRegistryPower(
        isCharging: Bool,
        isPluggedIn: Bool
    ) -> (watts: Double, flow: BatteryPowerFlow)? {
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("AppleSmartBattery")
        )
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        guard let voltage = readNumber(service, key: "Voltage"), voltage > 0,
              let rawCurrent = readUInt64(service, key: "InstantAmperage")
        else { return nil }

        let current = Double(Int64(bitPattern: rawCurrent))
        let watts = abs(current * Double(voltage)) / 1_000_000
        guard watts.isFinite, watts >= 0.5, watts < 500 else { return nil }
        return (
            watts,
            flow(isCharging: isCharging, isPluggedIn: isPluggedIn, current: current)
        )
    }

    /// Charging wins even if the current sign is odd on third-party batteries;
    /// a positive current while plugged in is float/trickle charging.
    private func flow(
        isCharging: Bool,
        isPluggedIn: Bool,
        current: Double
    ) -> BatteryPowerFlow {
        if isCharging { return .charging }
        if current < -1 { return .discharging }
        if isPluggedIn && current > 1 { return .charging }
        return .idle
    }

    /// The negotiated USB-C PD wattage (what macOS believes the adapter can
    /// supply), not the live input power. Cached for a minute to avoid polling
    /// the registry every sample.
    private func readAdapterWatts(isPluggedIn: Bool) -> Int? {
        guard isPluggedIn else { return nil }
        if let cachedAdapterWatts,
           Date().timeIntervalSince(cachedAdapterWatts.date) < 60 {
            return cachedAdapterWatts.watts
        }

        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("AppleSmartBattery")
        )
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        let raw = IORegistryEntryCreateCFProperty(
            service,
            "AdapterDetails" as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue()
        let details = raw as? NSDictionary
        let watts = (details?["Watts"] as? NSNumber)?.intValue
        let value = watts.flatMap { $0 > 0 ? $0 : nil }
        cachedAdapterWatts = (value, Date())
        return value
    }

    private func readBatteryInfo() -> (cycles: Int?, health: Int?) {
        // Cycle count and design capacity change very slowly; hitting the
        // IORegistry on every sample is unnecessary wakeup noise.
        if let cachedInfo, let cachedInfoDate,
           Date().timeIntervalSince(cachedInfoDate) < 300 {
            return cachedInfo
        }

        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("AppleSmartBattery")
        )
        guard service != 0 else { return (nil, nil) }
        defer { _ = IOObjectRelease(service) }

        let cycles = readNumber(service, key: "CycleCount")
        // MaxCapacity on the power-source dictionary is already a percentage.
        // For health we need the raw mAh value from AppleSmartBattery.
        let rawMaxCapacity = readNumber(service, key: "AppleRawMaxCapacity")
            ?? readNumber(service, key: "MaxCapacity")
        let designCapacity = readNumber(service, key: "DesignCapacity")

        var health: Int?
        if let rawMaxCapacity, let designCapacity, designCapacity > 0,
           rawMaxCapacity > 100, rawMaxCapacity <= designCapacity * 2 {
            let percent = Int((Double(rawMaxCapacity) / Double(designCapacity) * 100).rounded())
            health = min(100, max(0, percent))
        }

        let info = (cycles, health)
        cachedInfo = info
        cachedInfoDate = Date()
        return info
    }

    private func readNumber(_ service: io_service_t, key: String) -> Int? {
        readNSNumber(service, key: key)?.intValue
    }

    private func readUInt64(_ service: io_service_t, key: String) -> UInt64? {
        readNSNumber(service, key: key)?.uint64Value
    }

    private func readNSNumber(_ service: io_service_t, key: String) -> NSNumber? {
        IORegistryEntryCreateCFProperty(
            service,
            key as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() as? NSNumber
    }
}
