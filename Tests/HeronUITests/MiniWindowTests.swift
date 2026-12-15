import AppKit
import HeronCore
import SwiftUI
import Testing

@testable import HeronUI

@MainActor
@Suite struct MiniWindowTests {
    /// Stored tiles are made whole: one per metric (the first wins), never none.
    @Test func storedTilesAreMadeWhole() {
        let twice = [MiniTile(kind: .cpu, wide: true), MiniTile(kind: .cpu, wide: false), MiniTile(kind: .gpu, wide: false)]
        #expect(MiniTile.cleaned(twice) == [MiniTile(kind: .cpu, wide: true), MiniTile(kind: .gpu, wide: false)])
        #expect(MiniTile.cleaned([]) == MiniTile.defaults)
    }

    /// Add, size, drag and remove change the stored tiles, survive a relaunch, and never empty the window.
    @Test func editsAreKeptAndTheLastTileStays() {
        let d = scratchDefaults("mini-edits")
        let s = AppSettings(defaults: d)
        #expect(s.miniTiles == MiniTile.defaults)
        s.addMiniTile(.disk)
        s.addMiniTile(.disk)
        #expect(s.miniTiles.filter { $0.kind == .disk }.count == 1)
        #expect(s.miniTiles.last == MiniTile(kind: .disk, wide: false))
        s.setMiniTileWide(.disk, true)
        s.moveMiniTile(.disk, onto: .cpu)
        #expect(s.miniTiles.first == MiniTile(kind: .disk, wide: true))
        s.stepMiniTile(.disk, by: 1)
        #expect(s.miniTiles.map(\.kind).prefix(2) == [.cpu, .disk])
        #expect(AppSettings(defaults: d).miniTiles == s.miniTiles)
        for tile in s.miniTiles { s.removeMiniTile(tile.kind) }
        #expect(s.miniTiles.count == 1)
        s.miniWindowShown = true
        s.reset()
        #expect(s.miniTiles == MiniTile.defaults && !s.miniWindowShown)
    }

    /// A metric this Mac cannot read has no tile (never a placeholder); one it can read has one.
    @Test func aTileWithoutItsReadingIsLeftOut() {
        let s = AppSettings(defaults: scratchDefaults("mini-source"))
        var snap = Snapshot()
        snap.awaitingReadings = false
        let history = MetricHistory()
        #expect(MiniReading.make(.battery, snapshot: snap, history: history, settings: s, ai: nil) == nil)
        #expect(MiniReading.make(.fans, snapshot: snap, history: history, settings: s, ai: nil) == nil)
        #expect(MiniReading.make(.ai, snapshot: snap, history: history, settings: s, ai: nil) == nil)
        #expect(MiniReading.make(.cpu, snapshot: snap, history: history, settings: s, ai: nil) != nil)
    }

    /// A tile is red exactly when its menu bar item is: the same rule (`MenuBarSegment.isWarning`).
    @Test func aTileTurnsRedWithItsMenuBarItem() {
        let s = AppSettings(defaults: scratchDefaults("mini-red"))
        var snap = Snapshot()
        snap.awaitingReadings = false
        snap.cpuLowestLastMinute = 0.97
        let history = MetricHistory()
        let busy = MiniReading.make(.cpu, snapshot: snap, history: history, settings: s, ai: nil)
        #expect(busy?.isWarning == true)
        s.warnRed = false
        #expect(MiniReading.make(.cpu, snapshot: snap, history: history, settings: s, ai: nil)?.isWarning == false)
    }

    /// Two columns: a full tile takes a row; a half tile before it ends its row alone.
    @Test func fullTilesTakeARowAndHalfTilesPair() {
        // cpu gpu | memory (alone, network is wide) | network | temperature battery
        #expect(MiniGrid.rows([false, false, false, true, false, false]) == [[0, 1], [2], [3], [4, 5]])
        #expect(MiniGrid.rows([true]) == [[0]])
        #expect(MiniGrid.rows([false, false, false]) == [[0, 1], [2]])
        #expect(MiniGrid.rows([]).isEmpty)
    }
}
