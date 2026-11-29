import Darwin
import Foundation

final class CPUProvider {
    private var previous: [[UInt32]] = []

    func sample() -> CPUSnapshot {
        var snapshot = CPUSnapshot()
        // hw.perflevel* exists on Intel too (and reports every core as
        // "performance"), so only trust the split on Apple Silicon.
        snapshot.performanceCores = SystemInfo.isAppleSilicon ? SystemInfo.performanceCores : 0
        snapshot.efficiencyCores = SystemInfo.isAppleSilicon ? SystemInfo.efficiencyCores : 0
        snapshot.loadAverage = Self.loadAverage()

        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0

        let result = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &cpuCount,
            &info,
            &infoCount
        )

        guard result == KERN_SUCCESS, let info else { return snapshot }

        defer {
            let bytes = vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride)
            _ = vm_deallocate(
                mach_task_self_,
                vm_address_t(UInt(bitPattern: UnsafeRawPointer(info))),
                bytes
            )
        }

        let stateCount = Int(CPU_STATE_MAX)
        var current: [[UInt32]] = []
        current.reserveCapacity(Int(cpuCount))

        var allUser = 0.0
        var allSystem = 0.0
        var allIdle = 0.0
        var allNice = 0.0
        var perCore: [Double] = []
        perCore.reserveCapacity(Int(cpuCount))

        for core in 0..<Int(cpuCount) {
            let base = core * stateCount
            var ticks = [UInt32](repeating: 0, count: stateCount)
            for state in 0..<stateCount {
                ticks[state] = UInt32(bitPattern: info[base + state])
            }
            current.append(ticks)

            var deltas = [UInt32](repeating: 0, count: stateCount)
            if core < previous.count {
                for state in 0..<stateCount {
                    deltas[state] = ticks[state] &- previous[core][state]
                }
            }

            let user = Double(deltas[Int(CPU_STATE_USER)])
            let system = Double(deltas[Int(CPU_STATE_SYSTEM)])
            let idle = Double(deltas[Int(CPU_STATE_IDLE)])
            let nice = Double(deltas[Int(CPU_STATE_NICE)])
            let total = user + system + idle + nice
            let usage = total > 0 ? (user + system + nice) / total * 100 : 0
            perCore.append(min(100, max(0, usage)))

            allUser += user
            allSystem += system
            allIdle += idle
            allNice += nice
        }

        previous = current
        snapshot.perCore = perCore

        let total = allUser + allSystem + allIdle + allNice
        if total > 0 {
            snapshot.user = allUser / total * 100
            snapshot.system = allSystem / total * 100
            snapshot.idle = allIdle / total * 100
            snapshot.totalUsage = (allUser + allSystem + allNice) / total * 100
        }

        return snapshot
    }

    private static func loadAverage() -> [Double] {
        var values = [Double](repeating: 0, count: 3)
        let count = values.withUnsafeMutableBufferPointer { buffer in
            getloadavg(buffer.baseAddress, 3)
        }
        return count > 0 ? values : [0, 0, 0]
    }
}
