import Testing

@testable import HeronUI

/// Ledger: a number split from its unit when the text wraps ("24" / "h with over half left").
@Suite struct SweepAUnitsTests {
    @Test func numbersKeepTheirUnits() {
        #expect(Units.keepTogether("Resets within 24 h with over half left") == "Resets within 24\u{00A0}h with over half left")
        #expect(Units.keepTogether("Startup disk below 10 GB free") == "Startup disk below 10\u{00A0}GB free")
        #expect(Units.keepTogether("CPU above 95° for 30 s") == "CPU above 95° for 30\u{00A0}s")
        #expect(Units.keepTogether("Reads every 5 s when on battery") == "Reads every 5\u{00A0}s when on battery")
    }

    @Test func wordsAreLeftAlone() {
        #expect(Units.keepTogether("Heat, full disks, low battery") == "Heat, full disks, low battery")
        #expect(Units.keepTogether("1 slow app") == "1 slow app")
    }
}
