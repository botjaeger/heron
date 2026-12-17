import CoreGraphics
import Testing

@testable import HeronUI

/// Ledger: a chart label drawn where the curve runs ("Too hot from 90°" struck through by the line).
@Suite struct SweepAHeroLabelTests {
    @MainActor @Test func theThresholdLabelSitsAwayFromTheCurve() {
        let h: CGFloat = 110
        let ty = HeroStrip.y(0.8, height: h)
        // The curve just over the line: the label goes under the line.
        #expect(HeroStrip.labelY(threshold: ty, values: Array(repeating: 0.85, count: 24), height: h) > ty)
        // The curve well under the line: the label stays over it.
        #expect(HeroStrip.labelY(threshold: ty, values: Array(repeating: 0.2, count: 24), height: h) < ty)
    }
}
