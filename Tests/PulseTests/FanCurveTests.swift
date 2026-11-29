import Testing
@testable import Pulse

@Suite("Fan curve")
struct FanCurveTests {
    @Test func defaultCurveEndpointsAndInterpolation() {
        let curve = FanCurve(points: FanCurvePoint.defaults)

        #expect(curve.rpm(for: 40) == 1200)
        #expect(curve.rpm(for: 55) == 1200)
        #expect(curve.rpm(for: 65) == 2100)
        #expect(curve.rpm(for: 75) == 3000)
        #expect(curve.rpm(for: 80) == 3833)
        #expect(curve.rpm(for: 90) == 5500)
        #expect(curve.rpm(for: 120) == 5500)
    }

    @Test func curveSortsPoints() {
        let curve = FanCurve(points: [
            FanCurvePoint(temperature: 90, rpm: 5000),
            FanCurvePoint(temperature: 50, rpm: 1000),
            FanCurvePoint(temperature: 70, rpm: 3000),
        ])

        #expect(curve.rpm(for: 60) == 2000)
        #expect(curve.rpm(for: 80) == 4000)
    }

    @Test func duplicateTemperaturesDoNotDivideByZero() {
        let curve = FanCurve(points: [
            FanCurvePoint(temperature: 70, rpm: 2000),
            FanCurvePoint(temperature: 70, rpm: 4000),
            FanCurvePoint(temperature: 90, rpm: 6000),
        ])

        #expect((0...6000).contains(curve.rpm(for: 70)))
        #expect(curve.rpm(for: 90) == 6000)
    }

    @Test func emptyCurveReturnsZero() {
        #expect(FanCurve(points: []).rpm(for: 70) == 0)
    }

    @Test func governorHoldsWithinHysteresisBand() {
        var governor = FanCurveGovernor(hysteresis: 3)
        let curve = FanCurve(points: [
            FanCurvePoint(temperature: 50, rpm: 1000),
            FanCurvePoint(temperature: 90, rpm: 5000),
        ])

        #expect(governor.rpm(for: 60, curve: curve) == 2000)
        #expect(governor.rpm(for: 62, curve: curve) == 2000)
        #expect(governor.rpm(for: 64, curve: curve) == 2400)
        #expect(governor.rpm(for: 62, curve: curve) == 2400)
        #expect(governor.rpm(for: 61, curve: curve, force: true) == 2100)
    }

    @Test func governorResetForgetsLastValue() {
        var governor = FanCurveGovernor(hysteresis: 3)
        let curve = FanCurve(points: FanCurvePoint.defaults)

        _ = governor.rpm(for: 60, curve: curve)
        governor.reset()

        #expect(governor.lastTemperature == nil)
        #expect(governor.lastRPM == nil)
    }
}
