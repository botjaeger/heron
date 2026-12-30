import Foundation
import Testing

@testable import HeronUI

/// The Heron window's motion: every curve comes from `Motion`, and nothing moves under Reduce Motion.
@Suite struct SweepAMotionTests {
    @Test func reduceMotionMeansNoAnimation() {
        for animation in [Motion.quick, Motion.tip] {
            #expect(Motion.on(animation, reduce: true) == nil)
            #expect(Motion.on(animation, reduce: false) != nil)
        }
    }

    /// Every curve the Heron window moves with lives in `Motion`: a literal one elsewhere in its
    /// files would skip Reduce Motion.
    @Test func everyCurveComesFromMotion() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/HeronUI")
        for name in [
            "OverviewPage.swift", "OverviewEdit.swift", "HeronPages.swift", "PageUsage.swift", "TimePlot.swift", "SettingsView.swift", "WindowShell.swift", "SettingsParts.swift",
        ] {
            var text = try String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8)
            if let r = text.range(of: "enum Motion {") { text = String(text[..<r.lowerBound]) }
            for literal in ["withAnimation", ".easeIn(", ".easeOut(", ".easeInOut(", ".spring(", ".timingCurve(", ".linear("] {
                #expect(!text.contains(literal), "\(name) uses \(literal) outside Motion")
            }
        }
    }
}
