import AppKit
import SwiftUI
import Testing

@testable import HeronUI

// Guards for the classes sweep C found in the Heron Paper redesign
// (docs/workstreams/heron-redesign-defect-classes.md).

@Suite struct SweepCPaperTests {
    /// Class: navy is a fill (switch, primary button, chosen chip); as text its dark value reached
    /// only 1.6–2.4:1 on the dark surfaces ("Open in Heron" in every panel). Text in navy goes
    /// through `Theme.navyText`, which `ContrastTests` holds to 4.5:1.
    @Test func navyTextUsesTheTextColour() {
        let shapes = ["foregroundStyle(Theme.navy)", "foregroundColor(Theme.navy)"]
        for file in sourceFiles("HeronUI") {
            for shape in shapes {
                #expect(!file.text.contains(shape), "HeronUI/\(file.name) draws text in \(shape): use Theme.navyText")
            }
        }
    }

    /// Class: a panel row's long value ("100 W · USB-C Power Delivery · not charging") took the
    /// whole width, hid its key and was cut off. It goes under its key instead, so the row grows.
    @MainActor @Test func aLongPanelValueGoesUnderItsKey() {
        func height(_ value: String) -> CGFloat {
            let view = NSHostingView(rootView: PanelRowView(row: PanelRow(key: "Power adapter", value: value)).frame(width: 300))
            return view.fittingSize.height
        }
        let short = height("34°")
        let long = height("100 W · USB-C Power Delivery · not charging")
        #expect(long > short + 10, "long \(long) vs short \(short)")
    }
}
