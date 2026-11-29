import Foundation

/// Piecewise-linear temperature → RPM curve.
///
/// Kept separate from MetricsStore so the interpolation can be unit tested and
/// reused by both the manual curve editor and the automatic controller.
struct FanCurve: Equatable, Sendable {
    private(set) var points: [FanCurvePoint]

    init(points: [FanCurvePoint]) {
        self.points = points.sorted { $0.temperature < $1.temperature }
    }

    var isEmpty: Bool {
        points.isEmpty
    }

    /// Linear interpolation between the two nearest control points. Values
    /// outside the first/last point are clamped to the endpoint RPM so the fan
    /// never stops or overshoots because of a missing control point.
    func rpm(for temperature: Double) -> Int {
        guard let first = points.first, let last = points.last else { return 0 }
        guard temperature.isFinite else { return Int(first.rpm.rounded()) }
        if temperature <= first.temperature { return Int(first.rpm.rounded()) }
        if temperature >= last.temperature { return Int(last.rpm.rounded()) }

        for index in 1..<points.count {
            let left = points[index - 1]
            let right = points[index]
            guard right.temperature > left.temperature else { continue }
            guard temperature <= right.temperature else { continue }

            let ratio = (temperature - left.temperature) / (right.temperature - left.temperature)
            let value = left.rpm + (right.rpm - left.rpm) * ratio
            return Int(value.rounded())
        }

        return Int(last.rpm.rounded())
    }
}

/// Adds a temperature dead band so the fan does not audibly hunt around a
/// threshold. The RPM is recomputed only after the temperature moves by at
/// least `hysteresis` degrees, or when `force` is set (mode switch, curve edit).
struct FanCurveGovernor: Sendable {
    var hysteresis: Double = 3
    private(set) var lastTemperature: Double?
    private(set) var lastRPM: Int?

    mutating func reset() {
        lastTemperature = nil
        lastRPM = nil
    }

    mutating func rpm(for temperature: Double, curve: FanCurve, force: Bool = false) -> Int {
        if !force,
           let lastTemperature,
           let lastRPM,
           abs(temperature - lastTemperature) < hysteresis {
            return lastRPM
        }

        let rpm = curve.rpm(for: temperature)
        self.lastTemperature = temperature
        self.lastRPM = rpm
        return rpm
    }
}
