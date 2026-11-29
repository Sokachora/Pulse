import Foundation

struct SamplingOptions: Equatable, Sendable {
    var sensors: Bool
    var processes: Bool

    static let full = SamplingOptions(sensors: true, processes: true)
    static let background = SamplingOptions(sensors: false, processes: false)
}

final class SamplingEngine {
    typealias Handler = (MetricsSnapshot) -> Void

    private let queue = DispatchQueue(label: "com.sokach.pulse.sampling", qos: .utility)
    private let cpuProvider = CPUProvider()
    private let memoryProvider = MemoryProvider()
    private let networkProvider = NetworkProvider()
    private let batteryProvider = BatteryProvider()
    private let diskProvider = DiskProvider()
    private let sensorProvider = SensorProvider()
    private let processProvider = ProcessProvider()

    private var timer: DispatchSourceTimer?
    private var interval: TimeInterval = 5
    private var options: SamplingOptions = .background
    private var handler: Handler?
    private var running = false
    private var paused = false
    private var lastSnapshot = MetricsSnapshot.empty

    func start(interval: TimeInterval, options: SamplingOptions, handler: @escaping Handler) {
        queue.async {
            self.handler = handler
            self.interval = interval
            self.options = options
            self.running = true
            self.paused = false
            self.scheduleTimer()
            self.sampleNow()
        }
    }

    /// Applies schedule and workload changes in one hop so opening the popover
    /// does not trigger two back-to-back samples. `forceSample` produces one
    /// fresh snapshot even when neither the interval nor the workload changed.
    func update(interval: TimeInterval, options: SamplingOptions, forceSample: Bool = false) {
        queue.async {
            guard self.running else { return }

            let intervalChanged = abs(self.interval - interval) > 0.01
            let optionsChanged = self.options != options
            guard intervalChanged || optionsChanged || forceSample else { return }

            self.interval = interval
            self.options = options

            if intervalChanged {
                self.scheduleTimer()
            }
            if optionsChanged || forceSample {
                self.sampleNow()
            }
        }
    }

    func setPaused(_ paused: Bool) {
        queue.async {
            guard self.running, self.paused != paused else { return }
            self.paused = paused

            if paused {
                self.timer?.cancel()
                self.timer = nil
            } else {
                self.scheduleTimer()
                self.sampleNow()
            }
        }
    }

    func refreshNow() {
        queue.async {
            self.sampleNow()
        }
    }

    func stop() {
        queue.async {
            self.running = false
            self.timer?.cancel()
            self.timer = nil
        }
    }

    private func scheduleTimer() {
        timer?.cancel()
        timer = nil
        guard running, !paused else { return }

        let milliseconds = Int(max(0.1, interval) * 1000)
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(
            deadline: .now() + .milliseconds(milliseconds),
            repeating: .milliseconds(milliseconds),
            leeway: .milliseconds(150)
        )
        source.setEventHandler { [weak self] in
            self?.sampleNow()
        }
        source.resume()
        timer = source
    }

    private func sampleNow() {
        guard running, !paused else { return }

        let options = self.options
        var snapshot = MetricsSnapshot()
        snapshot.cpu = cpuProvider.sample()
        snapshot.memory = memoryProvider.sample()
        snapshot.network = networkProvider.sample()
        snapshot.battery = batteryProvider.sample()
        snapshot.disk = diskProvider.sample()
        snapshot.sensors = options.sensors ? sensorProvider.sample() : lastSnapshot.sensors
        if options.processes {
            snapshot.processes = processProvider.sample()
            snapshot.hasProcessSample = true
        } else {
            snapshot.processes = lastSnapshot.processes
            snapshot.hasProcessSample = lastSnapshot.hasProcessSample
        }
        snapshot.timestamp = Date()

        lastSnapshot = snapshot

        let handler = self.handler
        DispatchQueue.main.async {
            handler?(snapshot)
        }
    }
}
