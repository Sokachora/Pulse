import Foundation
import PulseProc

enum ProcessInspector {
    static func identity(of pid: Int32) -> (uid: UInt32, startTime: UInt64)? {
        var uid: UInt32 = 0
        var startTime: UInt64 = 0
        guard pulse_process_identity(pid, &uid, &startTime) != 0 else {
            return nil
        }
        return (uid, startTime)
    }

    /// Re-reads uid and start time from the kernel right before a kill. Guards
    /// against sending SIGTERM to a different process that reused the PID while
    /// the confirmation alert was open.
    static func matches(_ process: TopProcess) -> Bool {
        guard let identity = identity(of: process.pid) else { return false }
        return identity.uid == process.uid && identity.startTime == process.startTime
    }
}

final class ProcessProvider {
    private struct Baseline {
        let cpuTime: UInt64
        let date: Date
    }

    private var previous: [Int32: Baseline] = [:]
    private var records = [PulseProcessRecord](
        repeating: PulseProcessRecord(),
        count: 512
    )
    private var lastSampleDate = Date.distantPast
    private var lastProcesses: [TopProcess] = []

    func sample() -> [TopProcess] {
        let now = Date()
        // The memory tab refreshes at 1 s for the memory cards, but rescanning
        // ~500 processes with three syscalls each is too heavy for every tick.
        guard now.timeIntervalSince(lastSampleDate) >= 1.5 else {
            return lastProcesses
        }
        lastSampleDate = now

        let count = records.withUnsafeMutableBufferPointer { buffer -> Int32 in
            guard let base = buffer.baseAddress else { return 0 }
            return pulse_processes(base, Int32(buffer.count))
        }
        guard count > 0 else { return lastProcesses }

        var processes: [TopProcess] = []
        var nextBaselines: [Int32: Baseline] = [:]
        processes.reserveCapacity(Int(count))

        for index in 0..<Int(count) {
            let record = records[index]
            let name = withUnsafeBytes(of: record.name) { raw -> String in
                let bytes = raw.prefix { $0 != 0 }
                return String(bytes: bytes, encoding: .utf8) ?? "PID \(record.pid)"
            }

            var cpuPercent = 0.0
            if let baseline = previous[record.pid],
               record.cpu_time_ns >= baseline.cpuTime {
                let elapsed = now.timeIntervalSince(baseline.date)
                if elapsed > 0.05 {
                    let seconds = Double(record.cpu_time_ns - baseline.cpuTime) / 1_000_000_000
                    cpuPercent = seconds / elapsed * 100
                }
            }
            nextBaselines[record.pid] = Baseline(cpuTime: record.cpu_time_ns, date: now)

            processes.append(
                TopProcess(
                    pid: record.pid,
                    uid: record.uid,
                    startTime: record.start_time,
                    name: name,
                    footprint: record.footprint,
                    cpuPercent: min(6400, max(0, cpuPercent))
                )
            )
        }

        previous = nextBaselines

        // Keep the union of the busiest-by-CPU and largest-by-memory
        // processes, so the UI can offer both sort modes without resampling.
        var merged: [Int32: TopProcess] = [:]
        for process in processes.sorted(by: { $0.cpuPercent > $1.cpuPercent }).prefix(16) {
            merged[process.pid] = process
        }
        for process in processes.sorted(by: { $0.footprint > $1.footprint }).prefix(16) {
            merged[process.pid] = process
        }

        lastProcesses = merged.values.sorted { $0.footprint > $1.footprint }
        return lastProcesses
    }
}
