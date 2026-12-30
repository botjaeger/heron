import AppKit
import SwiftUI
import Testing

@testable import HeronCore
@testable import HeronUI

// The Heron window's Overview page: Right now's states and words from `Warnings`, the card of
// everything else, the hero's colours, the tiles' order, Update every (D4) and its pause, and the
// stacked labels setting.

@MainActor
@Suite struct OverviewPageTests {
    func calm() -> Snapshot {
        var s = Snapshot()
        s.cpu = CPUReading(user: 0.2, system: 0, idle: 0.8, cores: [], loadAverage: [])
        s.cpuLowestLastMinute = 0.1
        s.memory = MemoryReading(
            total: 36_000_000_000, app: 10_000_000_000, wired: 2, compressed: 0, cached: 0, free: 20_000_000_000, swapUsed: 0, pressure: .normal, pressurePercent: 0.3)
        s.disk = DiskReading(
            volumes: [VolumeReading(name: "Macintosh HD", path: "/", total: 1_000_000_000_000, available: 400_000_000_000, isInternal: true, format: "APFS")],
            readBytesPerSecond: 0, writeBytesPerSecond: 0)
        s.fans = [Fan(id: 0, name: "Fan", rpm: 1_200, minRPM: 0, maxRPM: 6_000)]
        s.battery = BatteryReading(present: true, percent: 0.7, isCharging: false, onAC: true)
        s.sensors = [Sensor(id: "c", name: "CPU 1", group: .cpu, celsius: 50, isKnown: true)]
        return s
    }

    func states(_ s: Snapshot, _ settings: AppSettings? = nil) -> [RightNow] {
        RightNow.states(s, settings: settings ?? AppSettings(defaults: scratchDefaults("rightnow")))
    }
    func state(_ s: Snapshot) -> RightNow { states(s)[0] }
    func also(_ s: Snapshot, lines: [AILimitLine] = []) -> [AlsoItem] {
        let settings = AppSettings(defaults: scratchDefaults("rightnow.also"))
        return AlsoItem.items(states(s, settings), limits: lines, settings: settings)
    }

    func line(left: Double, id: String = "c", title: String = "Weekly") -> AILimitLine {
        AILimitLine(
            account: AIAccount(id: id, provider: .claude, label: "Personal", signIn: .borrowed),
            metric: AIMetric(
                key: "weekly", title: title, value: .limit(used: 100 - left, limit: 100, unit: .percent, resetsAt: Date().addingTimeInterval(3 * 86400), period: nil)))
    }

    @Test func eachIssueHasItsStateAndPage() {
        #expect(state(calm()).kind == .cool)
        var hot = calm(); hot.sensors[0].celsius = Warnings.hotCelsius + 2
        #expect(state(hot).kind == .hot && state(hot).page == .section(.cpu))
        // The hottest sensor's own page: the GPU's, or Sensors for one with no page of its own.
        hot.sensors[0] = Sensor(id: "g", name: "GPU 1", group: .gpu, celsius: Warnings.hotCelsius + 2, isKnown: true)
        #expect(state(hot).page == .section(.gpu))
        hot.sensors[0] = Sensor(id: "s", name: "SSD 1", group: .ssd, celsius: Warnings.hotCelsius + 2, isKnown: true)
        #expect(state(hot).page == .section(.sensors))
        var busy = calm(); busy.cpuLowestLastMinute = Warnings.busyLoad
        #expect(state(busy).kind == .busy && state(busy).page == .section(.cpu))
        var fans = calm(); fans.fans[0].rpm = 6_000 * Warnings.fansNearMax
        #expect(state(fans).kind == .fans)
        var battery = calm(); battery.battery = BatteryReading(present: true, percent: Warnings.lowBattery - 0.06, isCharging: false, onAC: false)
        #expect(state(battery).kind == .battery && state(battery).page == .section(.battery))
    }

    /// Disk: nearly full by `Warnings.nearlyFullBytes`, and its words say that, never "95%".
    @Test func diskNearlyFullSaysItsFreeSpaceRule() {
        var disk = calm()
        disk.disk?.volumes[0].available = Warnings.nearlyFullBytes - 1_000_000_000
        let r = state(disk)
        #expect(r.kind == .disk && r.page == .section(.disk))
        #expect(r.thresholdLabel == "Nearly full under \(Format.diskBytes(Warnings.nearlyFullBytes)) free")
        // No history of the disk: its level now is the wave.
        #expect(r.chart == nil && r.level == disk.rootVolume?.usedFraction)
    }

    /// The first issue leads; every other is a row under the hero, AI limits last.
    @Test func severalIssuesLeadWithTheFirstAndListTheRest() {
        var s = calm()
        s.sensors[0].celsius = Warnings.hotCelsius + 2
        s.fans[0].rpm = 6_000
        #expect(states(s).map(\.kind) == [.hot, .fans])
        let rows = also(s, lines: [line(left: 20)])
        #expect(rows.map(\.title) == ["Fans near maximum", "Claude Weekly runs low"])
        #expect(rows.map(\.page) == [.section(.sensors), .aiUsage])
        #expect(rows.map(\.urgent) == [true, false])
        #expect(states(calm()).map(\.kind) == [.cool] && also(calm()).isEmpty)
    }

    /// A limit is listed only when it needs a look, and never in the hero.
    @Test func aiLimitsOnlyWhenUrgent() {
        #expect(also(calm(), lines: [line(left: 20)]).map(\.title) == ["Claude Weekly runs low"])
        let out = also(calm(), lines: [line(left: 5)])
        #expect(out.map(\.title) == ["Claude Weekly is nearly used up"] && out[0].urgent)
        #expect(out[0].detail?.hasPrefix("5% left. ") == true)
        #expect(also(calm(), lines: [line(left: 80)]).isEmpty)
    }

    /// Many limits: three rows, and the last one says how many more there are.
    @Test func manyLimitsStayThreeRows() {
        let lines = (0..<5).map { line(left: 5, id: "c\($0)", title: "Limit \($0)") }
        let rows = also(calm(), lines: lines)
        #expect(rows.count == AlsoItem.mostLimits && Set(rows.map(\.id)).count == rows.count)
        #expect(rows.last?.detail?.hasSuffix("2 more limits need a look.") == true)
        #expect(also(calm(), lines: Array(lines.prefix(4))).last?.detail?.hasSuffix("1 more limit needs a look.") == true)
        #expect(also(calm(), lines: Array(lines.prefix(3))).allSatisfy { $0.detail?.contains("more limit") == false })
    }

    /// Tiles follow the overview's order without hidden ones; Fans follow the section they were put after.
    @Test func tilesFollowTheOverviewOrder() {
        let settings = AppSettings(defaults: scratchDefaults("glance"))
        settings.setOverviewOrder([.battery, .memory, .cpu, .disk, .ai, .network, .gpu, .sensors])
        settings.setTileHidden(.disk, true)
        func ids() -> [String] { OverviewTiles.shown(calm(), settings, nil).map(\.id.id) }
        #expect(ids() == ["battery", "memory", "cpu", "sensors", "fans"])
        // Fans has a place of its own, kept with the order.
        settings.setTileOrder(OverviewArrange.move(settings.tileOrder, .fans, onto: .part(.memory)))
        #expect(ids() == ["battery", "fans", "memory", "cpu", "sensors"])
        #expect(settings.overviewOrder == [.battery, .memory, .cpu, .disk, .ai, .network, .gpu, .sensors])
        settings.setTileOrder(OverviewArrange.move(settings.tileOrder, .fans, onto: .part(.battery)))
        #expect(ids().first == "fans")
        settings.fansTileHidden = true
        #expect(!ids().contains("fans"))
    }

    /// A card's switch hides it from the dropdown only; a tile's switch, from the Overview page only.
    @Test func theDropdownAndTheOverviewPageHideApart() {
        let settings = AppSettings(defaults: scratchDefaults("glance-apart"))
        let all = OverviewTiles.shown(calm(), settings, nil).map(\.id)
        settings.setHidden(.sensors, true)
        #expect(settings.isHidden(.sensors) && OverviewTiles.shown(calm(), settings, nil).map(\.id) == all)
        settings.setTileHidden(.memory, true)
        #expect(!settings.isHidden(.memory) && OverviewTiles.shown(calm(), settings, nil).map(\.id) == all.filter { $0 != .part(.memory) })
    }

    /// A switch that is off shows its edge on the sheet.
    @Test func anOffSwitchIsVisible() {
        for dark in [false, true] {
            func h(_ p: (light: UInt32, dark: UInt32)) -> UInt32 { dark ? p.dark : p.light }
            #expect(Theme.contrast(h(Theme.Palette.switchOffEdge), h(Theme.Palette.sheet)) >= 3, "off edge on a sheet, dark \(dark)")
        }
    }

    /// The hero's words reach 4.5:1 on its ground and on the sheet tags; every number of the wave
    /// is on a tag, so the wave itself is decoration.
    @Test func heroColoursAreReadable() {
        for hero in Theme.Palette.heroes {
            for dark in [false, true] {
                func h(_ p: (light: UInt32, dark: UInt32)) -> UInt32 { dark ? p.dark : p.light }
                #expect(Theme.contrast(h(hero.label), h(hero.ground)) >= 4.5, "label on ground, dark \(dark)")
                #expect(Theme.contrast(h(Theme.Palette.ink), h(hero.ground)) >= 4.5, "ink on ground, dark \(dark)")
                #expect(Theme.contrast(h(hero.label), h(Theme.Palette.sheet)) >= 4.5, "label on a tag, dark \(dark)")
            }
        }
    }

    /// D4: 1 s, 2 s, 5 s, 1 min; the window draws still readings while it is not active.
    @Test func updateEveryAndItsPause() {
        #expect(AppSettings.intervals == [1, 2, 5, 60])
        #expect(AppSettings.intervals.map(AppSettings.intervalLabel) == ["1 second", "2 seconds", "5 seconds", "1 minute"])
        #expect(SettingsView.pauses(.inactive))
        #expect(!SettingsView.pauses(.key) && !SettingsView.pauses(.active))
        let live = Monitor()
        let still = live.frozenCopy()
        #expect(still !== live && still.snapshot == live.snapshot && still.history == live.history)
    }

    @Test func labelPlacementIsStoredAndReset() {
        let d = scratchDefaults("placement")
        let s = AppSettings(defaults: d)
        #expect(s.menuLabelPlacement == .beside)
        s.menuLabelPlacement = .above
        #expect(AppSettings(defaults: d).menuLabelPlacement == .above)
        s.reset()
        #expect(s.menuLabelPlacement == .beside && AppSettings(defaults: d).menuLabelPlacement == .beside)
    }

    /// Above stacks the tag over the value: a taller-than-wide box, never wider than beside.
    @Test func aboveStacksTheTagWithoutWideningTheItem() {
        let s = AppSettings(defaults: scratchDefaults("stack"))
        let segment = { MenuBarSegment(kind: .cpu, style: .text, snapshot: self.calm(), history: MetricHistory(), settings: s) }
        let beside = MenuBarRenderer.image(segment(), scale: 2)!.size
        s.menuLabelPlacement = .above
        let above = MenuBarRenderer.image(segment(), scale: 2)!.size
        #expect(above.width < beside.width, "\(above) vs \(beside)")
        #expect(
            segment().renderKey
                != MenuBarSegment(kind: .cpu, style: .text, snapshot: calm(), history: MetricHistory(), settings: AppSettings(defaults: scratchDefaults("stack2"))).renderKey)
    }

    /// Right now names only a limit the user picked for the card.
    @Test func rightNowNamesOnlyPickedLimits() {
        var o = AIUsageSettings()
        let lines = [line(left: 5)]
        #expect(AICardModel.picked(lines, o).isEmpty)
        o.cardChosen = [lines[0].id]
        #expect(AICardModel.picked(lines, o).map(\.id) == [lines[0].id])
    }
}
