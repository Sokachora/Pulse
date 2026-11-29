import Foundation
import Testing
@testable import Pulse

@Suite("Formatters")
struct FormattersTests {
    @Test func bytesRejectNonFinite() {
        #expect(Format.bytes(Double.infinity) == "—")
        #expect(Format.bytes(Double.nan) == "—")
        #expect(!Format.bytes(1e30).isEmpty)
    }

    @Test func zeroBytesReadNaturally() {
        #expect(Format.bytes(UInt64(0)) == "0 B")
        #expect(Format.bytes(0.0) == "0 B")
        #expect(Format.rate(0) == "0 B/s")
    }

    @Test func percentClamps() {
        #expect(Format.percent(-5) == "0%")
        #expect(Format.percent(105) == "100%")
        #expect(Format.percent(42.4) == "42%")
    }

    @Test func compactRate() {
        #expect(Format.compactRate(0) == "0")
        #expect(Format.compactRate(1_500) == "1K")
        #expect(Format.compactRate(1_500_000) == "1.4M")
        #expect(Format.compactRate(-10) == "0")
    }

    @Test func interfaceNames() {
        #expect(Format.interfaceName("—") == "—")
        #expect(Format.interfaceName("utun3") == "VPN (utun3)")
        #expect(Format.interfaceName("bridge0") == "网桥 (bridge0)")
        #expect(Format.interfaceName("ppp0") == "PPP (ppp0)")
    }

    @Test func batteryTime() {
        #expect(Format.batteryTime(nil) == "—")
        #expect(Format.batteryTime(0) == "—")
        #expect(Format.batteryTime(45) == "45 分钟")
        #expect(Format.batteryTime(125) == "2 小时 5 分")
    }
}
