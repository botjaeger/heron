import Foundation
import Testing

@testable import HeronUI

/// The Settings previews draw the menu bar item as an image, outside SwiftUI's observation: they
/// redraw on a settings change only through `MenuBarLabel.observe`. Every setting the item reads
/// must be read there too, or that setting's change waits for the next reading.
@Suite struct MenuBarPreviewTests {
    @Test func everySettingTheItemReadsIsObserved() throws {
        let text = try #require(sourceFiles("HeronUI").first { $0.name == "MenuBarLabel.swift" }?.text)
        let start = try #require(text.range(of: "static func observe(_ settings: AppSettings) -> AppSettings {"))
        let end = try #require(text.range(of: "\n    }\n", range: start.upperBound..<text.endIndex))
        let observed = String(text[start.upperBound..<end.lowerBound])
        let outside = text.replacingCharacters(in: start.lowerBound..<end.upperBound, with: "")
        // Helpers that read `menuItems` underneath.
        let viaMenuItems: Set<String> = ["style", "showsLabel", "shownItems", "isShown"]
        let regex = try NSRegularExpression(pattern: #"settings\.([a-zA-Z]+)"#)
        let names = Set(
            regex.matches(in: outside, range: NSRange(outside.startIndex..., in: outside)).compactMap {
                Range($0.range(at: 1), in: outside).map { String(outside[$0]) }
            })
        #expect(!names.isEmpty)
        for name in names {
            let property = viaMenuItems.contains(name) ? "menuItems" : name
            #expect(observed.contains("settings.\(property)"), "MenuBarLabel reads settings.\(name) but observe() does not")
        }
    }
}
