import Foundation

/// `Pulse --dump` prints one live sample. Useful for verifying provider output
/// in a terminal without opening the SwiftUI interface.
enum SnapshotCommand {
    static func runCLI() {
        let cpu = CPUProvider()
        let memory = MemoryProvider()
        let network = NetworkProvider()
        let battery = BatteryProvider()
        let disk = DiskProvider()
        let sensors = SensorProvider()
        let processes = ProcessProvider()

        // Prepare the delta-based providers, then take the real sample after
        // the process sampler's 1.5 s throttle so CPU and network rates are
        // meaningful.
        _ = cpu.sample()
        _ = network.sample()
        _ = disk.sample()
        _ = processes.sample()
        Thread.sleep(forTimeInterval: 1.6)

        let cpuSnapshot = cpu.sample()
        let memorySnapshot = memory.sample()
        let networkSnapshot = network.sample()
        let batterySnapshot = battery.sample()
        let diskSnapshot = disk.sample()
        let sensorSnapshot = sensors.sample()
        let processSnapshot = processes.sample()

        var lines: [String] = []
        lines.append("Pulse Snapshot")
        lines.append("time: \(ISO8601DateFormatter().string(from: Date()))")
        lines.append("model: \(SystemInfo.model) · chip: \(SystemInfo.chip)")
        lines.append("macOS: \(SystemInfo.operatingSystem)")
        lines.append("")

        lines.append("CPU")
        lines.append(
            "  total \(Format.percent(cpuSnapshot.totalUsage))"
                + " · user \(String(format: "%.1f", cpuSnapshot.user))%"
                + " · system \(String(format: "%.1f", cpuSnapshot.system))%"
                + " · idle \(String(format: "%.1f", cpuSnapshot.idle))%"
        )
        if cpuSnapshot.performanceCores > 0 || cpuSnapshot.efficiencyCores > 0 {
            lines.append("  P cores \(cpuSnapshot.performanceCores) · E cores \(cpuSnapshot.efficiencyCores)")
        }
        lines.append("  per core: " + cpuSnapshot.perCore.map { String(format: "%.0f%%", $0) }.joined(separator: " "))
        lines.append("  load: " + cpuSnapshot.loadAverage.map { String(format: "%.2f", $0) }.joined(separator: " "))
        lines.append("")

        lines.append("Memory")
        lines.append("  used \(Format.bytes(memorySnapshot.used)) / \(Format.bytes(memorySnapshot.total))")
        lines.append(
            "  app \(Format.bytes(memorySnapshot.app))"
                + " · wired \(Format.bytes(memorySnapshot.wired))"
                + " · compressed \(Format.bytes(memorySnapshot.compressed))"
                + " · cached \(Format.bytes(memorySnapshot.cached))"
                + " · free \(Format.bytes(memorySnapshot.free))"
        )
        lines.append(
            "  pressure \(memorySnapshot.pressure.rawValue)"
                + " · swap \(Format.bytes(memorySnapshot.swapUsed)) / \(Format.bytes(memorySnapshot.swapTotal))"
        )
        lines.append("")

        lines.append("Network")
        lines.append(
            "  ↓ \(Format.rate(networkSnapshot.downBytesPerSecond))"
                + " ↑ \(Format.rate(networkSnapshot.upBytesPerSecond))"
                + " · \(networkSnapshot.primaryInterface)"
        )
        lines.append(
            "  total ↓ \(Format.bytes(networkSnapshot.totalDown)) ↑ \(Format.bytes(networkSnapshot.totalUp))"
        )
        lines.append("")

        lines.append("Disk")
        lines.append(
            "  free \(Format.bytes(diskSnapshot.free)) / \(Format.bytes(diskSnapshot.total))"
                + " · read \(Format.rate(diskSnapshot.readBytesPerSecond))"
                + " · write \(Format.rate(diskSnapshot.writeBytesPerSecond))"
        )
        lines.append("")

        if let batterySnapshot {
            let flow: String
            switch batterySnapshot.powerFlow {
            case .charging: flow = "charging"
            case .discharging: flow = "discharging"
            case .idle: flow = "idle"
            }
            lines.append("Battery")
            lines.append(
                "  \(batterySnapshot.percentage)%"
                    + " · \(batterySnapshot.isCharging ? "charging" : (batterySnapshot.isPluggedIn ? "AC" : "discharging"))"
                    + " · remaining \(Format.batteryTime(batterySnapshot.timeRemainingMinutes))"
                    + " · health \(batterySnapshot.healthPercent.map { "\($0)%" } ?? "—")"
                    + " · cycles \(batterySnapshot.cycleCount.map(String.init) ?? "—")"
                    + " · power \(batterySnapshot.watts.map { String(format: "%.1f W", $0) } ?? "—") (\(flow))"
                    + " · adapter \(batterySnapshot.adapterWatts.map { "\($0) W" } ?? "—")"
            )
            lines.append("")
        }

        lines.append("Sensors")
        if !sensorSnapshot.available {
            lines.append("  AppleSMC unavailable")
        } else {
            lines.append("  #KEY \(sensorSnapshot.smcKeyCount.map(String.init) ?? "—")")
            if sensorSnapshot.fans.isEmpty {
                lines.append("  fans: SMC did not report any")
                let acpiFans = ACPIFanProbe.deviceNames
                lines.append(
                    "  ACPI fan devices: "
                        + (acpiFans.isEmpty ? "none" : acpiFans.joined(separator: ", "))
                )
            } else {
                for fan in sensorSnapshot.fans {
                    lines.append(
                        "  fan \(fan.index + 1): \(Format.rpm(fan.actualRPM)) RPM"
                            + " · range \(Format.rpm(fan.minRPM))–\(Format.rpm(fan.maxRPM))"
                            + " · \(fan.isManual ? "manual" : "auto")"
                    )
                }
            }
            lines.append("  cpu \(Format.temperature(sensorSnapshot.cpuTemperature))")
            for reading in sensorSnapshot.temperatures.prefix(10) {
                lines.append(
                    "  \(reading.key) [\(SMCKeyMap.label(for: reading.key))]: "
                        + Format.temperature(reading.celsius)
                )
            }
        }
        lines.append("")

        lines.append("Top processes (phys_footprint)")
        if processSnapshot.isEmpty {
            lines.append("  none readable")
        } else {
            for process in processSnapshot.prefix(10) {
                lines.append(
                    "  \(process.name) (PID \(process.pid), uid \(process.uid)): "
                        + String(format: "%.1f%% CPU · ", process.cpuPercent)
                        + Format.bytes(process.footprint)
                )
            }
        }

        print(lines.joined(separator: "\n"))
    }
}
