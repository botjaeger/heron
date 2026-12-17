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

    /// An account name with no spaces (an email) never breaks mid-word: one line, cut in the
    /// middle; a name of words may take two.
    @Test func accountLabelBreaksOnlyBetweenWords() {
        #expect(AIUsagePane.labelLines("you@example.com") == 1)
        #expect(AIUsagePane.labelLines("Attention Machine 1") == 2)
    }

    /// The panel history's scale sits at the left edge, where the oldest readings are, never at
    /// the right, where the newest curve strikes it through.
    @Test func panelScaleSitsAtTheLeft() {
        let text = sourceFiles("HeronUI").first { $0.name == "HistoryViews.swift" }?.text ?? ""
        #expect(!text.contains("scaleWidth"), "a trailing scale column came back")
        #expect(text.contains("Text(Self.text(top, item.unit, settings)).offset(y: -15)"))
    }

    /// Side by side, the Overview page's quick cards take the taller one's height. A layout test
    /// would need a window and the real fonts (ImageRenderer sizes each card on its own), so this
    /// guards the two modifiers that make it: the row's fixed height and each card's fill.
    @Test func quickCardsShareTheirHeight() {
        let text = sourceFiles("HeronUI").first { $0.name == "OverviewPage.swift" }?.text ?? ""
        #expect(text.contains("{ quickCards(s, showsAI: showsAI) }.fixedSize(horizontal: false, vertical: true)"))
        #expect(text.contains(".frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)"))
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
        #expect(text("UpdateView.swift").contains("services.laterUpdate() }.buttonStyle(PaperButtonStyle()).keyboardShortcut(.cancelAction)"))
    }
}
