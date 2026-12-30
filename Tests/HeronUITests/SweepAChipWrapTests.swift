import AppKit
import HeronCore
import SwiftUI
import Testing

@testable import HeronUI

/// Ledger: a row of pills cut off ("Also fans near…"), and a page wider than its window. The hero's
/// tags are whole or not there: a narrow window drops the span, then the threshold, and the hero
/// keeps one height and never asks for more width than its page.
@MainActor
@Suite struct SweepAChipWrapTests {
    func size(_ state: RightNow, width: CGFloat) -> CGSize {
        let root = RightNowHero(state: state) {}.environment(Monitor()).environment(AppSettings(defaults: scratchDefaults("sweepA.chips")))
        return NSHostingController(rootView: root).sizeThatFits(in: CGSize(width: width, height: 2000))
    }

    @Test func theHeroFitsItsPageWhateverItSays() {
        let long = RightNow(
            kind: .hot, title: "Memory pressure critical", line: "CPU performance core 12 is at 104°. The fans run at 100%.", page: .section(.sensors),
            nowLabel: "Hottest 104° now", thresholdLabel: "Nearly full under 25 GB free of the startup disk", span: "Last 10 min")
        let short = RightNow(kind: .cool, title: "All cool", line: "Nothing needs a look.", page: .section(.cpu), nowLabel: "CPU 4% now")
        // The smallest window's page, less its padding, and the comfortable one's.
        let chrome = WindowSidebar.width + 2 * SettingsView.margin + 2 * PageMetrics.side
        for width in [SettingsView.size.width - chrome, SettingsView.comfortableSize.width - chrome] {
            for state in [long, short] { #expect(size(state, width: width) == CGSize(width: width, height: RightNowHero.height), "\(state.title) at \(width)") }
        }
    }
}
