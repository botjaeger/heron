import Foundation
import Testing

@testable import HeronUI

/// The Heron window's motion: nothing moves under Reduce Motion, and a fan glyph follows its
/// fan's speed, stands still when the fan is off, and eases to a new speed without a jump.
@Suite struct SweepAMotionTests {
    @Test func reduceMotionMeansNoAnimation() {
        for animation in [
            Motion.glance, Motion.quick, Motion.fade, Motion.detail, Motion.morph, Motion.heroFill, Motion.heroGraph, Motion.heroLabels, Motion.footIn, Motion.footOut,
            Motion.restOut, Motion.tip,
        ] {
            #expect(Motion.on(animation, reduce: true) == nil)
            #expect(Motion.on(animation, reduce: false) != nil)
        }
    }

    @Test func fanSpeedFollowsItsRPM() throws {
        #expect(Motion.fanTurn(rpm: 0, maxRPM: 6000) == nil)
        let slow = try #require(Motion.fanTurn(rpm: 1200, maxRPM: 6000))
        let fast = try #require(Motion.fanTurn(rpm: 5800, maxRPM: 6000))
        #expect(fast < slow)
        #expect(Motion.fanTurn(rpm: 6000, maxRPM: 6000) == 0.16)
        #expect(Motion.fanTurn(rpm: 10, maxRPM: 6000) == 2.4)
    }

    @Test func aNewSpeedEasesInWithoutAJump() {
        let t0 = Date(timeIntervalSinceReferenceDate: 1000)
        var ramp = FanRamp()
        ramp.set(rate: 360, at: t0)
        let before = ramp.angle(at: t0.addingTimeInterval(2))
        #expect(ramp.rate(at: t0.addingTimeInterval(2)) == 360)
        ramp.set(rate: 36, at: t0.addingTimeInterval(2))
        let after = ramp.angle(at: t0.addingTimeInterval(2))
        // Same angle the instant the speed changes (mod one turn).
        #expect(abs(before.truncatingRemainder(dividingBy: 360) - after) < 0.001)
        // Halfway through the ramp, between the old and new speed.
        let mid = ramp.rate(at: t0.addingTimeInterval(2 + Motion.fanRamp / 2))
        #expect(mid > 36 && mid < 360)
        #expect(ramp.rate(at: t0.addingTimeInterval(2 + Motion.fanRamp)) == 36)
        // Off: it comes to rest.
        ramp.set(rate: FanRamp.rate(turn: nil), at: t0.addingTimeInterval(5))
        let rest = ramp.angle(at: t0.addingTimeInterval(6))
        #expect(ramp.angle(at: t0.addingTimeInterval(9)) == rest)
    }

    /// Every curve the Heron window moves with lives in `Motion`: a literal one elsewhere in its
    /// files would skip Reduce Motion.
    @Test func everyCurveComesFromMotion() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/HeronUI")
        for name in ["OverviewPage.swift", "HeronPages.swift", "SettingsParts.swift"] {
            var text = try String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8)
            if let r = text.range(of: "enum Motion {") { text = String(text[..<r.lowerBound]) }
            for literal in ["withAnimation", ".easeIn(", ".easeOut(", ".easeInOut(", ".spring(", ".timingCurve(", ".linear("] {
                #expect(!text.contains(literal), "\(name) uses \(literal) outside Motion")
            }
        }
    }
}
