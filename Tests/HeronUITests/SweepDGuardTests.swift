import Foundation
import Testing

@testable import HeronCore
@testable import HeronUI

/// Sweep D (Heron Paper, before 1.3.1): the defect classes the renders showed, each guarded.
@MainActor
@Suite struct SweepDGuardTests {
    /// A failed check is never shown as "up to date" (the green dot): Settings › Updates and About
    /// read the same helper.
    @Test func failedCheckIsNotUpToDate() {
        let now = Date()
        #expect(UpdatesPane.upToDate(.idle, checking: false, lastCheck: now, foundNothing: true))
        #expect(!UpdatesPane.upToDate(.failed("The network connection was lost."), checking: false, lastCheck: now, foundNothing: true))
        #expect(!UpdatesPane.upToDate(.idle, checking: true, lastCheck: now, foundNothing: true))
        #expect(!UpdatesPane.upToDate(.idle, checking: false, lastCheck: nil, foundNothing: true))
        let about = sourceFiles("HeronUI").first { $0.name == "AboutView.swift" }?.text ?? ""
        #expect(about.contains("UpdatesPane.upToDate("), "About decides up to date on its own")
    }

    /// An account name with no spaces (an email) never breaks mid-word: one line, cut in the middle.
    @Test func anAccountNameIsNeverBrokenAcrossLines() {
        let text = sourceFiles("HeronUI").first { $0.name == "SettingsAIUsage.swift" }?.text ?? ""
        #expect(text.contains("Text(AIText.accountName(account, among: list)).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)"))
    }

    /// A chart's scale stands in room of its own beside the plot, never under the curve, where the
    /// line struck it through. Every chart over time is the one `TimePlot`.
    @Test func theScaleStandsBesideThePlot() {
        let files = sourceFiles("HeronUI")
        let plot = files.first { $0.name == "TimePlot.swift" }?.text ?? ""
        #expect(plot.contains(".padding(.trailing, room)"))
        #expect(plot.contains(".frame(width: room - 7, alignment: .leading).position(x: w + 7 + (room - 7) / 2, y: y)"))
        for name in ["HistoryViews.swift", "PageUsage.swift", "OverviewSections.swift"] {
            #expect(files.first { $0.name == name }?.text.contains("TimePlot(") == true, "\(name) draws a chart of its own")
        }
    }

    /// The removed mini window's settings are deleted at launch, once, like every retired key.
    @Test func miniWindowKeysAreRemoved() {
        let defaults = scratchDefaults("retired-mini")
        defaults.set(true, forKey: "miniWindowShown")
        defaults.set(Data("[]".utf8), forKey: "miniTiles")
        _ = AppSettings(defaults: defaults)
        #expect(defaults.object(forKey: "miniWindowShown") == nil)
        #expect(defaults.object(forKey: "miniTiles") == nil)
    }

    /// A shadow is never brown in dark mode, where it vanishes into the paper: each one picks
    /// `Theme.shadowDark` there (`paperShadow`, `PaperWell`).
    @Test func noBrownShadowInDarkMode() {
        for file in sourceFiles("HeronUI") {
            #expect(!file.text.contains("color: Theme.shadow.opacity"), "\(file.name): a brown shadow in both modes")
        }
    }

    /// Every sheet closes with Escape: a Cancel bound to `.cancelAction`, or `onExitCommand` on a
    /// sheet whose one button is Done; the update window's Later is its Escape.
    @Test func sheetsCloseWithEscape() {
        let files = sourceFiles("HeronUI")
        func text(_ name: String) -> String { files.first { $0.name == name }?.text ?? "" }
        #expect(text("AboutView.swift").contains(".onExitCommand(perform: onDone)"))
        #expect(text("SettingsUpdates.swift").contains(".onExitCommand(perform: done)"))
        #expect(text("UpdateView.swift").contains("services.laterUpdate() }.buttonStyle(PaperButtonStyle()).keyboardShortcut(.cancelAction)"))
    }
}
