import Darwin
import Foundation
import IOKit

/// Capacity comes from statfs; throughput is the delta of the cumulative
/// Bytes(Read)/Bytes(Write) counters on every IOBlockStorageDriver.
final class DiskProvider {
    private var previousRead: UInt64 = 0
    private var previousWritten: UInt64 = 0
    private var previousTime: Date?

    func sample() -> DiskSnapshot {
        var snapshot = DiskSnapshot()

        var stats = statfs()
        if "/".withCString({ statfs($0, &stats) }) == 0 {
            let blockSize = UInt64(stats.f_bsize)
            let total = UInt64(stats.f_blocks) * blockSize
            let free = UInt64(stats.f_bavail) * blockSize
            snapshot.total = total
            snapshot.free = free
            snapshot.used = total > free ? total - free : 0
        }

        // A failed IOKit read must not become a zero baseline, otherwise the
        // next successful sample reports the entire counter as one second of
        // traffic.
        guard let counters = readIOCounters() else { return snapshot }

        let now = Date()
        snapshot.totalRead = counters.read
        snapshot.totalWritten = counters.written

        defer {
            previousRead = counters.read
            previousWritten = counters.written
            previousTime = now
        }

        guard let previousTime else { return snapshot }
        let elapsed = now.timeIntervalSince(previousTime)
        guard elapsed > 0.2, elapsed < 60 else { return snapshot }
        guard counters.read >= previousRead, counters.written >= previousWritten else {
            return snapshot
        }

        snapshot.readBytesPerSecond = Double(counters.read - previousRead) / elapsed
        snapshot.writeBytesPerSecond = Double(counters.written - previousWritten) / elapsed
        return snapshot
    }

    private func readIOCounters() -> (read: UInt64, written: UInt64)? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("IOBlockStorageDriver"),
            &iterator
        ) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }

        var read: UInt64 = 0
        var written: UInt64 = 0
        var foundStatistics = false

        var service = IOIteratorNext(iterator)
        while service != 0 {
            if let statistics = IORegistryEntryCreateCFProperty(
                service,
                "Statistics" as CFString,
                kCFAllocatorDefault,
                0
            )?.takeRetainedValue() as? [String: Any] {
                read &+= (statistics["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
                written &+= (statistics["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
                foundStatistics = true
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }

        return foundStatistics ? (read, written) : nil
    }
}
