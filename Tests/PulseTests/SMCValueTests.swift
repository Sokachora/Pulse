import Testing
@testable import Pulse

@Suite("SMC value decoding")
struct SMCValueTests {
    @Test func sp78() {
        let value = SMCValue(key: "TC0P", dataType: "sp78", bytes: [0x37, 0x00])
        #expect(abs((value.rawNumber ?? 0) - 55) < 0.001)
        #expect(abs((value.temperature ?? 0) - 55) < 0.001)
    }

    @Test func sp78Negative() {
        let value = SMCValue(key: "TEST", dataType: "sp78", bytes: [0xFE, 0x80])
        #expect(abs((value.rawNumber ?? 0) - (-1.5)) < 0.001)
        #expect(value.temperature == nil)
    }

    @Test func fpe2() {
        let value = SMCValue(key: "F0Ac", dataType: "fpe2", bytes: [0x0B, 0xB8])
        #expect(abs((value.rawNumber ?? 0) - 750) < 0.001)
        #expect(value.intValue == 750)
        #expect(value.temperature == nil)
    }

    @Test func ui8AndUI16AndUI32() {
        #expect(SMCValue(key: "FNum", dataType: "ui8 ", bytes: [0x02]).intValue == 2)
        #expect(SMCValue(key: "TST1", dataType: "ui16", bytes: [0x12, 0x34]).intValue == 0x1234)
        #expect(
            SMCValue(key: "#KEY", dataType: "ui32", bytes: [0x00, 0x00, 0x01, 0x00]).intValue == 256
        )
    }

    @Test func floatLittleEndian() {
        let bits = Float(55).bitPattern
        let bytes: [UInt8] = [
            UInt8(bits & 0xFF),
            UInt8((bits >> 8) & 0xFF),
            UInt8((bits >> 16) & 0xFF),
            UInt8((bits >> 24) & 0xFF),
        ]
        let value = SMCValue(key: "Tg0D", dataType: "flt ", bytes: bytes)
        #expect(abs((value.rawNumber ?? 0) - 55) < 0.001)
        #expect(abs((value.temperature ?? 0) - 55) < 0.001)
    }

    @Test func implausibleTemperatureIsRejected() {
        #expect(SMCValue(key: "TC0J", dataType: "sp78", bytes: [0x00, 0x00]).temperature == nil)
        #expect(SMCValue(key: "TST2", dataType: "ui8 ", bytes: [0x37]).temperature == nil)
    }

    @Test func unknownType() {
        #expect(SMCValue(key: "TST3", dataType: "ch8*", bytes: [1, 2, 3, 4]).rawNumber == nil)
    }

    @Test func hugeFloatDoesNotTrapIntConversion() {
        let bits = Float(1e30).bitPattern
        let bytes: [UInt8] = [
            UInt8(bits & 0xFF),
            UInt8((bits >> 8) & 0xFF),
            UInt8((bits >> 16) & 0xFF),
            UInt8((bits >> 24) & 0xFF),
        ]
        let value = SMCValue(key: "TST4", dataType: "flt ", bytes: bytes)
        #expect(value.rawNumber != nil)
        #expect(value.intValue == nil)
        #expect(value.temperature == nil)
    }
}
