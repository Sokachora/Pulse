import Foundation
import Testing
@testable import Pulse

@Suite("History export")
struct HistoryExporterTests {
    @Test @MainActor func csvShape() {
        let sample = HistorySample(
            timestamp: Date(timeIntervalSince1970: 0),
            cpuUsage: 12.5,
            memoryUsed: 1_000,
            memoryTotal: 2_000,
            pressure: .warning,
            networkDown: 10,
            networkUp: 20,
            diskRead: 30,
            diskWrite: 40,
            batteryPercent: 55
        )

        let csv = HistoryExporter.csv(from: [sample])
        let lines = csv.split(separator: "\n")

        #expect(lines.count == 2)
        #expect(lines[0].contains("cpu_percent"))
        #expect(lines[0].contains("disk_write_bps"))

        let fields = lines[1].split(separator: ",")
        #expect(fields.count == 10)
        #expect(String(fields[1]) == "12.5")
        #expect(String(fields[4]) == "warning")
        #expect(String(fields[9]) == "55")
    }

    @Test @MainActor func csvWithoutBatteryLeavesFieldEmpty() {
        let sample = HistorySample(
            timestamp: Date(timeIntervalSince1970: 0),
            cpuUsage: 1,
            memoryUsed: 1,
            memoryTotal: 2,
            pressure: .normal,
            networkDown: 0,
            networkUp: 0,
            diskRead: 0,
            diskWrite: 0,
            batteryPercent: nil
        )

        let line = HistoryExporter.csv(from: [sample]).split(separator: "\n")[1]
        #expect(line.hasSuffix(","))
    }
}
