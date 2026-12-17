import SwiftUI
import Testing

@testable import HeronCore
@testable import HeronUI

/// `MenuBarStrip`, the menu bar item live before the clock: Settings › Menu bar's preview and
/// Settings › General's Menu bar card. In the card's narrow column the clock took the whole strip and
/// the item was laid out at zero width (heron-snap settings-general-*, 2026-12-17).
@MainActor
@Suite struct MenuBarStripTests {
    /// Light pixels: the dark strip's white ink, its thin bars included.
    func ink(_ image: CGImage?) -> Int {
        guard let image, let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return -1 }
        let row = image.bytesPerRow
        var count = 0
        for y in 0..<image.height {
            for x in 0..<image.width where bytes[y * row + x * 4] > 120 && bytes[y * row + x * 4 + 3] > 120 { count += 1 }
        }
        return count
    }

    /// The card's strip at the card's width (108 pt inside its padding) draws the item's metrics,
    /// not only the clock: it has more ink than the same strip with every item hidden.
    @Test func theNarrowStripDrawsTheItem() async throws {
        let settings = AppSettings(defaults: scratchDefaults("menubar-strip"))
        for kind in MenuItemKind.allCases { settings.setShown(kind, [.cpu, .memory, .disk].contains(kind)) }
        // Real readings: the item is then wider than the strip, as in the app.
        let monitor = Monitor()
        monitor.start()
        for _ in 0..<50 where monitor.snapshot.awaitingReadings || monitor.snapshot.cpu == nil { try await Task.sleep(for: .milliseconds(100)) }
        monitor.stop()
        #expect(!monitor.snapshot.awaitingReadings && monitor.snapshot.cpu != nil)
        func render() -> Int {
            ink(MenuBarRenderer.bitmap(MenuBarStrip(dark: true, height: 40, showsClock: false).frame(width: 108).environment(monitor).environment(settings), scale: 2))
        }
        let withItems = render()
        for kind in MenuItemKind.allCases { settings.setShown(kind, false) }
        let clockOnly = render()
        #expect(withItems > clockOnly + 50)
    }

    /// Same helper: Settings › General's card shows the strip the Menu bar page shows.
    @Test func theGeneralCardUsesTheMenuBarPagesStrip() {
        let view = sourceFiles("HeronUI").first { $0.name == "SettingsView.swift" }?.text ?? ""
        #expect(view.contains("MenuBarStrip(dark: colorScheme == .dark, height: 40, showsClock: false)"))
    }
}
