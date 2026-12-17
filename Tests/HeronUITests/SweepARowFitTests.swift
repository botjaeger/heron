import AppKit
import SwiftUI
import Testing

@testable import HeronUI

/// Ledger: a row's words squeezed to a sliver by its control ("Card show / s / Your chose / n").
@Suite struct SweepARowFitTests {
    @MainActor @Test func aWideControlMovesUnderTheWordsInsteadOfSqueezingThem() {
        let row = OptionRow(title: "Card shows", hint: "Your chosen limits, or the pinned ones first") {
            HStack(spacing: 0) { ForEach(["Most urgent", "Pinned", "Chosen"], id: \.self) { Text($0).padding(.horizontal, 10) } }.fixedSize()
        }
        .frame(width: 250)
        let height = NSHostingView(rootView: row).fittingSize.height
        // Words at a readable width take three short lines; a sliver of a column takes ten.
        #expect(height < 110)
    }
}
