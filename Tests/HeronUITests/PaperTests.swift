import AppKit
import SwiftUI
import Testing

@testable import HeronCore
@testable import HeronUI

/// Heron Paper (the redesign, B1–B3): the palette's paper pairs, the
/// chart hover stamp in local time, and process icons without a "Measuring…".
@Suite struct PaperPaletteTests {
    /// Text drawn on a paper fill of its own (not in `textBackgrounds`) reaches 4.5:1 in both
    /// modes: white text on navy (the primary button, a switch that is on).
    @Test func textOnPaperFillsMeetsAA() {
        let p = Theme.Palette.self
        #expect(Theme.contrast(0xFFFFFF, p.navy.light) >= 4.5, "light white on navy")
        #expect(Theme.contrast(0xFFFFFF, p.navy.dark) >= 4.5, "dark white on navy")
        // The red button of Reset… and Remove Account.
        #expect(Theme.contrast(0xFFFFFF, p.destructive.light) >= 4.5, "light white on destructive")
        #expect(Theme.contrast(0xFFFFFF, p.destructive.dark) >= 4.5, "dark white on destructive")
        // The default process icon's white glyph on its graphite tile: non-text, 3:1.
        #expect(Theme.contrast(0xFFFFFF, p.processTile) >= 3)
    }
}

@Suite struct ChartStampTests {
    let tokyo = TimeZone(identifier: "Asia/Tokyo")!
    // Thu 10 Dec 2026 11:02:00 UTC = 20:02 in Tokyo.
    let base = Date(timeIntervalSince1970: 1_796_900_520)

    @Test func stampsAreLocalTime() {
        let now = base.addingTimeInterval(6 * 86_400)
        #expect(ChartStamp.text(base, now: now, timeZone: tokyo) == "Thu 10 Dec 20:02 · 6 d ago")
        #expect(ChartStamp.text(base, now: base.addingTimeInterval(8 * 60), timeZone: tokyo) == "20:02 · 8 min ago")
        #expect(ChartStamp.text(base.addingTimeInterval(-51), now: base, timeZone: tokyo) == "20:01:09 · 51 s ago")
        #expect(ChartStamp.text(base, now: base, timeZone: tokyo) == "20:02:00 · now")
    }

    @Test func neverAUTCLabel() {
        for ago: TimeInterval in [0, 30, 600, 7200, 3 * 86_400] {
            let text = ChartStamp.text(base, now: base.addingTimeInterval(ago), timeZone: TimeZone(identifier: "UTC")!)
            #expect(!text.contains("UTC") && !text.contains("GMT"), "\(text)")
        }
    }
}

@MainActor
@Suite struct ProcessIconTests {
    /// The list waiting for its first readings keeps the height of its rows and draws none; with
    /// no rows and nothing on its way there is no card.
    @Test func waitingListKeepsItsRowsHeight() {
        let rows = (0..<5).map { ProcessList.Row(name: "proc\($0)", value: "1%", amount: 0.01, pid: nil) }
        func height(_ list: ProcessList) -> CGFloat { NSHostingView(rootView: list.frame(width: 300)).fittingSize.height }
        let full = height(ProcessList(title: "Top processes", rows: rows, color: Theme.cpu))
        let waiting = height(ProcessList(title: "Top processes", rows: [], color: Theme.cpu, waiting: true))
        #expect(abs(full - waiting) < 0.5, "full \(full), waiting \(waiting)")
        #expect(height(ProcessList(title: "Top processes", rows: [], color: Theme.cpu)) < 1)
    }

    /// Heron's own pid has an icon of its own or none (swift test runs a plain binary), looked up
    /// once: the second ask comes from the cache.
    @Test func iconsAreCachedPerProcess() {
        let pid = ProcessInfo.processInfo.processIdentifier
        let before = ProcessIcons.lookups
        let first = ProcessIcons.icon(pid: pid, name: "xctest")
        let second = ProcessIcons.icon(pid: pid, name: "xctest")
        #expect(ProcessIcons.lookups == before + 1)
        #expect(first === second)
        // A plain binary has no app bundle: the default icon is drawn for it.
        #expect(ProcessIcons.lookup(pid: -1) == nil)
    }

    /// Class: a list waiting for readings wrote "Measuring…" (a placeholder). No view says it.
    @Test func noMeasuringPlaceholder() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/HeronUI")
        var found: [String] = []
        for file in try FileManager.default.contentsOfDirectory(atPath: dir.path) where file.hasSuffix(".swift") {
            let text = try String(contentsOf: dir.appendingPathComponent(file), encoding: .utf8)
            if text.contains("\"Measuring") { found.append(file) }
        }
        #expect(found.isEmpty, "\(found)")
    }
}

/// The hover tooltip never covers the dot it describes, on any chart Heron draws.
@Suite struct ChartTooltipTests {
    @Test func theTooltipNeverCoversTheDot() {
        let tip = CGSize(width: 130, height: 40)
        for size in [CGSize(width: 300, height: 120), CGSize(width: 560, height: 160), CGSize(width: 300, height: 50)] {
            for fx in stride(from: 0.0, through: 1.0, by: 0.1) {
                for fy in stride(from: 0.0, through: 1.0, by: 0.1) {
                    let point = CGPoint(x: size.width * fx, y: size.height * fy)
                    let c = ChartHoverMark.tipCenter(point: point, size: size, tip: tip)
                    let box = CGRect(x: c.x - tip.width / 2, y: c.y - tip.height / 2, width: tip.width, height: tip.height)
                    let dot = CGRect(x: point.x - 4.5, y: point.y - 4.5, width: 9, height: 9)
                    #expect(!box.intersects(dot), "\(size) \(point): \(box)")
                }
            }
        }
    }

    /// Two lines (the Processor page's performance and efficiency cores): neither dot is covered.
    @Test func theTooltipCoversNoDotOfAnyLine() {
        let tip = CGSize(width: 190, height: 56)
        let size = CGSize(width: 700, height: 220)
        for fx in stride(from: 0.0, through: 1.0, by: 0.1) {
            for (a, b) in [(0.1, 0.9), (0.45, 0.55), (0.2, 0.3), (0.8, 0.95), (0.05, 0.98)] {
                let points = [CGPoint(x: size.width * fx, y: size.height * a), CGPoint(x: size.width * fx, y: size.height * b)]
                let c = ChartHoverMark.tipCenter(points: points, size: size, tip: tip)
                let box = CGRect(x: c.x - tip.width / 2, y: c.y - tip.height / 2, width: tip.width, height: tip.height)
                for p in points {
                    #expect(!box.intersects(CGRect(x: p.x - 4.5, y: p.y - 4.5, width: 9, height: 9)), "\(points): \(box)")
                }
            }
        }
    }
}

/// A switch that is on reads as on: its knob stands out from the navy well in both modes.
@Suite struct SwitchKnobTests {
    @Test func theOnKnobStandsOutFromTheWell() {
        let knob = Theme.Palette.switchKnobOn, well = Theme.Palette.navy
        #expect(Theme.contrast(knob.light, well.light) >= 3)
        #expect(Theme.contrast(knob.dark, well.dark) >= 3)
    }
}
