import Foundation
import Testing
@testable import Pulse

@Suite("App settings")
struct AppSettingsTests {
    @Test @MainActor func defaultsAndPersistence() throws {
        let suiteName = "PulseTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.menuBarMetric == .cpu)
        #expect(settings.menuBarChart)
        #expect(settings.visibleInterval == 1)
        #expect(settings.idleInterval == 5)

        settings.menuBarMetric = .network
        settings.menuBarChart = false
        settings.visibleInterval = 2
        settings.idleInterval = 10
        settings.selectedFanIndex = 1
        settings.curvePoints = [
            FanCurvePoint(temperature: 50, rpm: 1200),
            FanCurvePoint(temperature: 80, rpm: 4000),
            FanCurvePoint(temperature: 95, rpm: 5800),
        ]

        let restored = AppSettings(defaults: defaults)
        #expect(restored.menuBarMetric == .network)
        #expect(!restored.menuBarChart)
        #expect(restored.visibleInterval == 2)
        #expect(restored.idleInterval == 10)
        #expect(restored.selectedFanIndex == 1)
        #expect(restored.curvePoints.count == 3)
        #expect(restored.curvePoints[1].temperature == 80)
        #expect(restored.curvePoints[1].rpm == 4000)
    }

    @Test @MainActor func invalidStoredIntervalFallsBack() throws {
        let suiteName = "PulseTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(17.0, forKey: "pulse.visibleInterval")
        defaults.set(999.0, forKey: "pulse.idleInterval")

        let settings = AppSettings(defaults: defaults)
        #expect(settings.visibleInterval == 1)
        #expect(settings.idleInterval == 5)
    }
}
