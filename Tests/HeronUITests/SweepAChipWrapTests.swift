import AppKit
import Foundation
import HeronCore
import SwiftUI
import Testing

@testable import HeronUI

/// Ledger: a row of pills cut off ("Also fans near…"). The hero's "Also …" row is one row at a
/// fixed height (so the card never changes height when a state comes or goes): the chips that fit
/// and "+n more", never a chip cut short.
@Suite struct SweepAChipWrapTests {
    @MainActor func height(more: [String]) -> CGFloat {
        let state = RightNow(
            kind: .hot, title: "Too hot", line: "CPU 92°, from 90° is too hot", page: .section(.sensors), more: more,
            nowLabel: "Hottest 92°", span: "Last 10 min")
        let settings = AppSettings(defaults: scratchDefaults("sweepA.chips"))
        let root = RightNowHero(state: state) {}.environment(Monitor()).environment(settings).frame(width: 420)
        return NSHostingView(rootView: root).fittingSize.height
    }

    @MainActor @Test func theHeroKeepsOneHeightWhateverItsChips() {
        let none = height(more: [])
        let one = height(more: ["Also busy"])
        let five = height(more: ["Also busy", "Also fans near max", "Also memory pressure critical", "Also disk nearly full", "Also low battery"])
        #expect(none == one)
        #expect(one == five)
    }

    /// Every pill row in the Overview page's hero sits in a WrapLayout, or is one of the
    /// fixed-size "Also …" rows ViewThatFits picks from: an HStack of pills that may squeeze
    /// elides the last one.
    @Test func noPillRowIsAnHStack() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Sources/HeronUI/OverviewPage.swift"), encoding: .utf8)
        let lines = source.components(separatedBy: "\n")
        var opener: [String] = []
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasSuffix("{") { opener.append(trimmed) }
            if trimmed.hasPrefix("pill(") || trimmed.hasPrefix("ForEach(state.more") || trimmed.hasPrefix("if let t = state.thresholdLabel { pill(") {
                let wraps = opener.last?.hasPrefix("WrapLayout(") == true
                let fitted =
                    opener.last == "HStack(spacing: 6) {" && trimmed.hasPrefix("ForEach(state.more.prefix(shown)")
                    && source.contains("ViewThatFits(in: .horizontal) {\n                    ForEach(Array(stride(from: state.more.count")
                #expect(wraps || fitted, "\(trimmed)")
            }
            if trimmed.hasPrefix("}") && !opener.isEmpty { opener.removeLast() }
        }
    }
}
