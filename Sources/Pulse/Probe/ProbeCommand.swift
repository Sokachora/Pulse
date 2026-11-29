import AppKit
import Foundation

enum ProbeCommand {
    static func runCLI() {
        print(report())
    }

    @MainActor
    static func copyReportWithConfirmation() {
        // Enumerating every SMC key can take a moment; keep it off the main
        // thread so the menu bar stays responsive.
        Task.detached(priority: .userInitiated) {
            let report = report()
            await MainActor.run {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(report, forType: .string)

                let alert = NSAlert()
                alert.messageText = "SMC 探测结果已复制"
                alert.informativeText = "把剪贴板内容发给我，我可以据此补全你机型的温度 key 映射。"
                alert.addButton(withTitle: "好")
                NSApp.activate(ignoringOtherApps: true)
                alert.runModal()
            }
        }
    }

    static func report() -> String {
        var lines: [String] = []
        lines.append("Pulse SMC Probe")
        lines.append("generated: \(ISO8601DateFormatter().string(from: Date()))")
        lines.append("macOS: \(SystemInfo.operatingSystem)")
        lines.append("model: \(SystemInfo.model)")
        lines.append("chip: \(SystemInfo.chip)")
        lines.append("logical CPUs: \(SystemInfo.logicalCPUCount)")
        if SystemInfo.isAppleSilicon {
            lines.append("performance cores: \(SystemInfo.performanceCores)")
            lines.append("efficiency cores: \(SystemInfo.efficiencyCores)")
        } else {
            lines.append("core split: non-hybrid (hw.perflevel is not meaningful on Intel)")
        }
        lines.append("physical memory: \(Format.bytes(SystemInfo.physicalMemory))")
        lines.append("purge tool: \(MemoryReleaser.purgeExecutablePath ?? "missing")")

        lines.append("fan helper: not used (read-only build; no SMC writes)")
        lines.append("")

        lines.append("SMC struct layout: \(SMCConnection.layoutIsValid ? "80-byte OK" : "INVALID")")

        guard let smc = SMCConnection() else {
            lines.append("AppleSMC: unavailable")
            lines.append("结论：本机无法打开 AppleSMC 用户客户端，风扇/温度读取不可用。")
            return lines.joined(separator: "\n")
        }

        lines.append("AppleSMC: available")
        lines.append("#KEY: \(smc.keyCount().map { String($0) } ?? "unavailable")")

        let enumeratedKeys = smc.allKeys()
        let enumeratedSet = Set(enumeratedKeys)

        let fnumValue = smc.read("FNum")
        if let fnumValue {
            lines.append("FNum: \(fnumValue.displayValue) [\(fnumValue.dataType)]")
        } else {
            lines.append("FNum: unavailable")
        }
        let fanCount = fnumValue?.intValue ?? 0

        if fanCount > 0 {
            lines.append("")
            lines.append("Fans:")
            for index in 0..<min(fanCount, 8) {
                let actual = smc.read("F\(index)Ac")?.displayValue ?? "—"
                let minimum = smc.read("F\(index)Mn")?.displayValue ?? "—"
                let maximum = smc.read("F\(index)Mx")?.displayValue ?? "—"
                let target = smc.read("F\(index)Tg")?.displayValue ?? "—"
                let mode = smc.read("F\(index)Md")?.intValue
                let modeText: String
                switch mode {
                case 0: modeText = "auto"
                case 1: modeText = "manual"
                default: modeText = "unknown"
                }
                lines.append(
                    "F\(index): actual=\(actual) min=\(minimum) max=\(maximum) target=\(target) mode=\(modeText)"
                )
            }
        }

        lines.append("")
        lines.append("Enumerated F* keys:")
        let fanKeys = enumeratedKeys.filter { $0.hasPrefix("F") }
        if fanKeys.isEmpty {
            lines.append("(none)")
        } else {
            for key in fanKeys {
                if let value = smc.read(key) {
                    lines.append("\(key) [\(value.dataType)]: \(value.displayValue)")
                } else {
                    lines.append("\(key): unreadable")
                }
            }
        }

        let acpiFans = ACPIFanProbe.deviceNames
        lines.append("")
        lines.append(
            "ACPI fan devices (PNP0C0B): "
                + (acpiFans.isEmpty ? "none" : acpiFans.joined(separator: ", "))
        )
        if fanCount == 0 && !acpiFans.isEmpty {
            lines.append(
                "诊断：SMC 报告 FNum=0，但固件存在 ACPI 风扇设备。"
                    + "常见于黑苹果 VirtualSMC/SMCSuperIO 未适配该机型的 EC，或 SMC 未暴露风扇 key。"
                    + "Pulse 只读，不会写入 ACPI/EC，也不会锁定风扇。"
            )
        }

        lines.append("")
        lines.append("Temperature candidates:")
        for key in SMCKeyMap.temperatureCandidates {
            guard let value = smc.read(key) else {
                lines.append("\(key): unavailable")
                continue
            }
            let temperature = value.temperature.map { String(format: "%.2f°C", $0) } ?? "—"
            lines.append("\(key) [\(value.dataType)]: \(temperature) raw=\(value.displayValue)")
        }

        lines.append("")
        lines.append("Enumerated T* keys beyond the static candidates:")
        var extras: [String] = []
        for key in enumeratedKeys where key.hasPrefix("T") {
            if key != key.uppercased(), enumeratedSet.contains(key.uppercased()) { continue }
            if SMCKeyMap.temperatureCandidates.contains(key) { continue }
            guard let value = smc.read(key), let temperature = value.temperature else { continue }
            extras.append("\(key) [\(value.dataType)]: \(String(format: "%.2f°C", temperature))")
        }
        if extras.isEmpty {
            lines.append("(none)")
        } else {
            lines.append(contentsOf: extras)
        }

        lines.append("")
        lines.append("Write keys present (not written):")
        for key in ["F0Md", "F0Tg", "F0Mn", "F0Mx"] {
            if let value = smc.read(key) {
                lines.append("\(key) [\(value.dataType)]: \(value.displayValue)")
            } else {
                lines.append("\(key): unavailable")
            }
        }

        lines.append("")
        lines.append("结论：只读探测完成，没有写入 SMC。")
        lines.append("下一步需要单独做一次受控写入测试（写入 → 立即恢复 auto），才能确认风扇控制是否可用。")
        return lines.joined(separator: "\n")
    }
}
