import Darwin
import Foundation

final class MemoryProvider {
    private var cachedPageSize: UInt64?

    func sample() -> MemorySnapshot {
        var snapshot = MemorySnapshot()
        snapshot.total = SystemInfo.physicalMemory

        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size
        )
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, rebound, &count)
            }
        }
        guard result == KERN_SUCCESS else { return snapshot }

        let pageSize = resolvedPageSize()

        let appPages = max(0, Int64(stats.internal_page_count) - Int64(stats.purgeable_count))
        let wiredPages = Int64(stats.wire_count)
        let compressedPages = Int64(stats.compressor_page_count)
        let cachedPages = Int64(stats.external_page_count) + Int64(stats.purgeable_count)
        let freePages = Int64(stats.free_count) + Int64(stats.speculative_count)

        snapshot.app = UInt64(appPages) * pageSize
        snapshot.wired = UInt64(wiredPages) * pageSize
        snapshot.compressed = UInt64(compressedPages) * pageSize
        snapshot.cached = UInt64(cachedPages) * pageSize
        snapshot.free = UInt64(freePages) * pageSize
        snapshot.used = min(snapshot.total, snapshot.app + snapshot.wired + snapshot.compressed)

        var level: Int32 = 1
        var levelSize = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &levelSize, nil, 0) == 0 {
            switch level {
            case 2: snapshot.pressure = .warning
            case 4: snapshot.pressure = .critical
            default: snapshot.pressure = .normal
            }
        }

        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0 {
            snapshot.swapUsed = swap.xsu_used
            snapshot.swapTotal = swap.xsu_total
        }

        // Keep the three big buckets coherent with physical memory even when the
        // kernel counters shift between samples.
        if snapshot.used > snapshot.total {
            snapshot.used = snapshot.total
        }

        return snapshot
    }

    private func resolvedPageSize() -> UInt64 {
        if let cachedPageSize { return cachedPageSize }
        let value = UInt64(SystemInfo.sysctlInt("hw.pagesize") ?? 16384)
        let resolved = value > 0 ? value : 16384
        cachedPageSize = resolved
        return resolved
    }
}
