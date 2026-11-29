import Foundation

/// One sampled row, kept for the sparklines, the pressure history and CSV
/// export. Sizes in bytes, transfer rates in bytes/second.
struct HistorySample: Sendable, Identifiable {
    var id: Date { timestamp }

    var timestamp: Date
    var cpuUsage: Double
    var memoryUsed: UInt64
    var memoryTotal: UInt64
    var pressure: MemoryPressure
    var networkDown: Double
    var networkUp: Double
    var diskRead: Double
    var diskWrite: Double
    var batteryPercent: Int?
}
