import AppKit
import Foundation
import UniformTypeIdentifiers

@MainActor
enum HistoryExporter {
    nonisolated static func csv(from samples: [HistorySample]) -> String {
        var lines: [String] = [
            "time,cpu_percent,memory_used_bytes,memory_total_bytes,memory_pressure,"
                + "network_down_bps,network_up_bps,disk_read_bps,disk_write_bps,battery_percent"
        ]
        let formatter = ISO8601DateFormatter()

        for sample in samples {
            let fields: [String] = [
                formatter.string(from: sample.timestamp),
                String(format: "%.1f", sample.cpuUsage),
                String(sample.memoryUsed),
                String(sample.memoryTotal),
                sample.pressure.rawValue,
                String(format: "%.0f", sample.networkDown),
                String(format: "%.0f", sample.networkUp),
                String(format: "%.0f", sample.diskRead),
                String(format: "%.0f", sample.diskWrite),
                sample.batteryPercent.map(String.init) ?? "",
            ]
            lines.append(fields.joined(separator: ","))
        }

        return lines.joined(separator: "\n") + "\n"
    }

    static func presentSavePanel(samples: [HistorySample]) {
        guard !samples.isEmpty else {
            NSSound.beep()
            return
        }
        presentSavePanel(csv: csv(from: samples), sampleCount: samples.count)
    }

    static func presentSavePanel(csv: String, sampleCount: Int) {
        guard sampleCount > 0 else {
            NSSound.beep()
            return
        }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType.commaSeparatedText]
        panel.nameFieldStringValue = "Pulse-history-\(fileStamp()).csv"
        panel.canCreateDirectories = true
        panel.title = "导出采样历史"

        NSApp.activate(ignoringOtherApps: true)
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try csv.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                presentError(error)
            }
        }
    }

    private static func fileStamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }

    private static func presentError(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = "导出失败"
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "好")
        alert.runModal()
    }
}
