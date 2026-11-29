import Foundation
import Testing
@testable import Pulse

@Suite("Battery power")
struct BatteryPowerTests {
    @Test func powerTextNamesTheDirection() {
        #expect(
            BatterySnapshot(watts: 18.4, powerFlow: .discharging).powerText
                == "放电 18.4 W"
        )
        #expect(
            BatterySnapshot(watts: 26.5, powerFlow: .charging).powerText
                == "充电 26.5 W"
        )
    }

    @Test func powerTextHandlesIdleAndMissingReadings() {
        #expect(BatterySnapshot(watts: 0.8, powerFlow: .idle).powerText == "0.8 W")
        #expect(BatterySnapshot(watts: nil, powerFlow: .idle).powerText == nil)
    }
}
