import SwiftUI

struct EnergyTab: View {
    @ObservedObject var store: MetricsStore
    @State private var showAllTemperatures = false

    private var sensors: SensorSnapshot { store.snapshot.sensors }

    var body: some View {
        VStack(spacing: Space.m) {
            if let battery = store.snapshot.battery {
                batteryCard(battery)
            } else {
                noBatteryCard
            }
            fanCard
            temperatureCard
        }
    }

    // MARK: - Battery

    private func batteryCard(_ battery: BatterySnapshot) -> some View {
        Card {
            VStack(alignment: .leading, spacing: Space.s) {
                HStack(alignment: .top, spacing: Space.m) {
                    Image(systemName: batterySymbol(battery))
                        .font(.system(size: 19))
                        .foregroundStyle(batteryColor(battery))
                        .frame(width: 24, height: 24)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(batteryState(battery))
                            .font(Typo.caption)
                            .foregroundStyle(.secondary)
                        Text("\(battery.percentage)%")
                            .font(Typo.metricLarge)
                            .lineLimit(1)
                    }

                    Spacer(minLength: Space.s)

                    VStack(alignment: .trailing, spacing: 2) {
                        Text(batteryTime(battery))
                            .font(Typo.bodyMedium)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        if battery.powerText != nil || battery.adapterWatts != nil {
                            HStack(spacing: 4) {
                                if let power = battery.powerText {
                                    Text(power)
                                        .foregroundStyle(.secondary)
                                }
                                if battery.powerText != nil, battery.adapterWatts != nil {
                                    Text("·")
                                        .foregroundStyle(.tertiary)
                                }
                                if let adapter = battery.adapterWatts {
                                    Text("适配器 \(adapter) W")
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .font(Typo.caption)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        }
                        HStack(spacing: 5) {
                            if let health = battery.healthPercent {
                                Text("健康 \(health)%")
                                    .foregroundStyle(health < 80 ? Theme.orange : .secondary)
                            }
                            if let cycles = battery.cycleCount {
                                Text("循环 \(cycles)")
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .font(Typo.caption)
                    }
                }

                CapacityBar(
                    fraction: Double(battery.percentage) / 100,
                    color: batteryColor(battery)
                )
            }
        }
    }

    private var noBatteryCard: some View {
        Card {
            HStack(alignment: .top, spacing: Space.m) {
                Image(systemName: "powerplug")
                    .font(.system(size: 18))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)

                VStack(alignment: .leading, spacing: 2) {
                    Text("未检测到电池")
                        .font(Typo.bodyMedium)
                    InfoNote("台式机或当前电源不提供电池信息；功耗读数需要电池硬件支持。")
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func batteryState(_ battery: BatterySnapshot) -> String {
        if battery.isCharging { return "充电中" }
        if battery.isPluggedIn { return "已接电源" }
        return "电池供电"
    }

    private func batteryTime(_ battery: BatterySnapshot) -> String {
        if battery.isCharging {
            return "充满 \(Format.batteryTime(battery.timeRemainingMinutes))"
        }
        return "剩余 \(Format.batteryTime(battery.timeRemainingMinutes))"
    }

    private func batterySymbol(_ battery: BatterySnapshot) -> String {
        if battery.isCharging { return "battery.100.bolt" }
        if battery.percentage <= 10 { return "battery.0" }
        if battery.percentage <= 35 { return "battery.25" }
        if battery.percentage <= 60 { return "battery.50" }
        if battery.percentage <= 85 { return "battery.75" }
        return "battery.100"
    }

    private func batteryColor(_ battery: BatterySnapshot) -> Color {
        if battery.percentage <= 10 && !battery.isPluggedIn { return Theme.red }
        if battery.percentage <= 25 && !battery.isPluggedIn { return Theme.orange }
        return Theme.green
    }

    // MARK: - Fan

    private var fanCard: some View {
        Card {
            VStack(alignment: .leading, spacing: Space.s) {
                HStack(spacing: Space.m) {
                    Image(systemName: "fanblades")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(fanModeText)
                            .font(Typo.caption)
                            .foregroundStyle(.secondary)
                        Text(fanValueText)
                            .font(.system(
                                size: store.selectedFan == nil ? 15 : 17,
                                weight: .semibold
                            ).monospacedDigit())
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(1)

                    Spacer(minLength: Space.xs)

                    VStack(alignment: .trailing, spacing: 1) {
                        Text("CPU 温度")
                            .font(Typo.caption)
                            .foregroundStyle(.secondary)
                        Text(Format.temperature(sensors.cpuTemperature))
                            .font(Typo.metricSmall)
                            .foregroundStyle(
                                Theme.temperatureColor(sensors.cpuTemperature)
                            )
                    }
                    .fixedSize()
                    .layoutPriority(2)

                    FanDial(
                        fraction: dialFraction,
                        color: Theme.temperatureColor(sensors.cpuTemperature)
                    )
                    .fixedSize()
                }

                if let fan = store.selectedFan, fan.maxRPM > fan.minRPM {
                    HStack(spacing: Space.m) {
                        Text("最低 \(Format.rpm(fan.minRPM)) RPM")
                        Text("最高 \(Format.rpm(fan.maxRPM)) RPM")
                        Spacer()
                        Text(fan.isManual ? "手动" : "自动")
                            .foregroundStyle(fan.isManual ? Theme.orange : .secondary)
                    }
                    .font(Typo.caption)
                    .foregroundStyle(.tertiary)
                } else if sensors.acpiFanDevices > 0 {
                    InfoNote(
                        "固件中有 \(sensors.acpiFanDevices) 个 ACPI 风扇设备，但 VirtualSMC/SMCSuperIO "
                            + "没有把转速暴露给 macOS。Pulse 只读，不会写入 ACPI/EC。"
                    )
                }
            }
        }
    }

    private var fanModeText: String {
        guard let fan = store.selectedFan else {
            if sensors.acpiFanDevices > 0 { return "风扇 · 固件" }
            return sensors.available ? "风扇 · 未暴露" : "风扇 · 未检测到"
        }
        return "风扇 · \(fan.isManual ? "手动" : "自动")"
    }

    private var fanValueText: String {
        guard let fan = store.selectedFan else {
            if sensors.acpiFanDevices > 0 { return "SMC 未暴露" }
            return sensors.available ? "无风扇" : "—"
        }
        return "\(Format.rpm(fan.actualRPM)) RPM"
    }

    private var dialFraction: Double {
        guard let temperature = sensors.cpuTemperature else { return 0 }
        return min(1, max(0, (temperature - 30) / 60))
    }

    // MARK: - Temperatures

    private var temperatureCard: some View {
        Card {
            VStack(alignment: .leading, spacing: Space.s) {
                CardTitle(
                    "温度",
                    trailing: sensors.temperatures.isEmpty
                        ? nil
                        : "\(sensors.temperatures.count) 个可读"
                )

                if !sensors.available {
                    InfoNote("未检测到 AppleSMC；此机型可能无法读取温度，或系统限制了访问。")
                } else if sensors.temperatures.isEmpty {
                    InfoNote("没有读到可用的温度传感器。")
                } else {
                    let visible = showAllTemperatures
                        ? sensors.temperatures
                        : Array(sensors.temperatures.prefix(8))

                    ForEach(visible) { reading in
                        HStack(spacing: Space.s) {
                            Text(SMCKeyMap.label(for: reading.key))
                                .font(Typo.label)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            Text(reading.key)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.tertiary)
                                .frame(width: 40, alignment: .leading)

                            Text(Format.temperature(reading.celsius))
                                .font(Typo.bodyMedium)
                                .monospacedDigit()
                                .frame(width: 46, alignment: .trailing)
                        }
                        .frame(minHeight: 18)
                    }

                    if sensors.temperatures.count > 8 {
                        Button(showAllTemperatures ? "收起" : "显示全部 \(sensors.temperatures.count) 个") {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                showAllTemperatures.toggle()
                            }
                        }
                        .buttonStyle(.plain)
                        .font(Typo.captionMedium)
                        .foregroundStyle(Theme.blue)
                        .padding(.top, 2)
                    }

                    if let keyCount = sensors.smcKeyCount {
                        InfoNote("#KEY \(keyCount) · AppleSMC")
                    }
                }
            }
        }
    }
}