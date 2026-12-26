import AppKit
import SwiftUI
import Testing

@testable import HeronCore
@testable import HeronUI

// The Heron window's Overview page (B8) and Menu bar page (B9): Right now's states and words from
// `Warnings`, the hero's colours, At a glance's order, Update every (D4) and its pause, the
// stacked labels setting, and the reasons an option is greyed.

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

    func state(_ s: Snapshot, _ settings: AppSettings? = nil, lines: [AILimitLine] = [], ai: Bool = false) -> RightNow {
        RightNow.make(s, settings: settings ?? AppSettings(defaults: scratchDefaults("rightnow")), lines: lines, showsAI: ai)
    }

    func line(left: Double) -> AILimitLine {
        AILimitLine(
            account: AIAccount(id: "c", provider: .claude, label: "Personal", signIn: .borrowed),
            metric: AIMetric(
                key: "weekly", title: "Weekly", value: .limit(used: 100 - left, limit: 100, unit: .percent, resetsAt: Date().addingTimeInterval(3 * 86400), period: nil)))
    }

    @Test func eachIssueHasItsStateAndPage() {
        #expect(state(calm()).kind == .cool)
        var hot = calm(); hot.sensors[0].celsius = Warnings.hotCelsius + 2
        #expect(state(hot).kind == .hot && state(hot).page == .section(.sensors))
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
        #expect(r.levelThreshold == Warnings.nearlyFullFraction(total: 1_000_000_000_000))
    }

    /// The first issue leads; every other is an "Also …" pill, AI limits last.
    @Test func severalIssuesLeadWithTheFirstAndListTheRest() {
        var s = calm()
        s.sensors[0].celsius = Warnings.hotCelsius + 2
        s.fans[0].rpm = 6_000
        let r = state(s, lines: [line(left: 20)], ai: true)
        #expect(r.kind == .hot)
        #expect(r.more == ["Also fans near max", "Also Claude running low"])
    }

    /// Several at once: the hero pages through every state, each listing the others as "Also".
    @Test func everyStateIsAPageListingTheOthers() {
        var s = calm()
        s.sensors[0].celsius = Warnings.hotCelsius + 2
        s.fans[0].rpm = 6_000
        let all = RightNow.states(s, settings: AppSettings(defaults: scratchDefaults("rightnow.pages")), lines: [line(left: 20)], showsAI: true)
        #expect(all.map(\.kind) == [.hot, .fans, .aiLow])
        #expect(all[1].more == ["Also too hot", "Also Claude running low"])
        #expect(all[2].more == ["Also too hot", "Also fans near max"])
        #expect(RightNow.states(calm(), settings: AppSettings(defaults: scratchDefaults("rightnow.one")), lines: [], showsAI: false).map(\.kind) == [.cool])
    }

    /// A swipe steps once it has gone far enough sideways: fingers left is the next card.
    @Test func aSwipeStepsOnlyPastItsDistance() {
        #expect(SwipeTracker.step(travel: -(SwipeTracker.distance - 1)) == nil)
        #expect(SwipeTracker.step(travel: -SwipeTracker.distance) == 1)
        #expect(SwipeTracker.step(travel: SwipeTracker.distance + 10) == -1)
    }

    @Test func aiLimitsOnlyWhenShownAndOnlyWhenUrgent() {
        #expect(state(calm(), lines: [line(left: 20)], ai: true).kind == .aiLow)
        #expect(state(calm(), lines: [line(left: 5)], ai: true).kind == .aiOut)
        #expect(state(calm(), lines: [line(left: 20)], ai: false).kind == .cool)
        #expect(state(calm(), lines: [line(left: 80)], ai: true).kind == .cool)
    }

    /// Tiles follow the overview's order without hidden sections or AI usage; Fans come last.
    @Test func tilesFollowTheOverviewOrderFansLast() {
        let settings = AppSettings(defaults: scratchDefaults("glance"))
        settings.setOverviewOrder([.battery, .memory, .cpu, .disk, .ai, .network, .gpu, .sensors])
        settings.setHidden(.disk, true)
        let ids = AtAGlance.tiles(calm(), settings).map(\.id)
        #expect(ids == ["battery", "memory", "cpu", "sensors", "fans"])
    }

    /// The hero's words reach 4.5:1 on its ground and on the sheet pills; tile glyphs 3:1.
    @Test func anOffSwitchIsVisible() {
        for dark in [false, true] {
            func h(_ p: (light: UInt32, dark: UInt32)) -> UInt32 { dark ? p.dark : p.light }
            #expect(Theme.contrast(h(Theme.Palette.switchOffEdge), h(Theme.Palette.sheet)) >= 3, "off edge on a sheet, dark \(dark)")
            #expect(Theme.contrast(h(Theme.Palette.switchKnobOff), h(Theme.Palette.stock)) >= 3, "off knob on its well, dark \(dark)")
        }
    }

    @Test func heroAndTileColoursAreReadable() {
        for hero in Theme.Palette.heroes {
            for dark in [false, true] {
                func h(_ p: (light: UInt32, dark: UInt32)) -> UInt32 { dark ? p.dark : p.light }
                #expect(Theme.contrast(h(hero.label), h(hero.ground)) >= 4.5, "label on ground, dark \(dark)")
                #expect(Theme.contrast(h(Theme.Palette.ink), h(hero.ground)) >= 4.5, "ink on ground, dark \(dark)")
                #expect(Theme.contrast(h(hero.label), h(Theme.Palette.sheet)) >= 4.5, "label on a pill, dark \(dark)")
                // The curve is the hero's one graphic: 3:1, WCAG's non-text contrast.
                #expect(Theme.contrast(h(hero.line), h(hero.ground)) >= 3, "line on ground, dark \(dark)")
            }
        }
        let settings = AppSettings(defaults: scratchDefaults("glance-colour"))
        for tile in AtAGlance.tiles(calm(), settings) {
            #expect(Theme.contrast(0xFFFFFF, tile.fill) >= 3, "\(tile.id)")
        }
    }

    /// D4: 1 s, 2 s, 5 s, 1 min; the window draws still readings while it is not active.
    @Test func updateEveryAndItsPause() {
        #expect(AppSettings.intervals == [1, 2, 5, 60])
        #expect(AppSettings.intervals.map(AppSettings.intervalLabel) == ["1 s", "2 s", "5 s", "1 min"])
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

    /// Menu bar page: what an option for all items leaves out is said under the item it leaves out.
    @Test func exemptItemsSayWhy() {
        #expect(MenuBarPane.Exempt.note(.cpu) == nil && MenuBarPane.Exempt.note(.ai) == nil)
        #expect(MenuBarPane.Exempt.note(.network) == "Red warnings: a fast transfer is never a problem, so Network never turns red.")
        #expect(MenuBarPane.Exempt.note(.temperature) == "Colour: Temperature always uses the menu bar’s own ink.")
    }

    /// Menu bar page: an item dropped in the other group is shown or hidden there, at that place.
    @Test func anItemMovesBetweenShownAndHidden() {
        let s = AppSettings(defaults: scratchDefaults("groups"))
        for kind in MenuItemKind.allCases { s.setShown(kind, [.cpu, .memory].contains(kind)) }
        func group(_ shown: Bool) -> [MenuItemKind] { s.menuItems.filter { $0.enabled == shown }.map(\.kind) }
        s.placeItem(.disk, before: .memory, shown: true)
        #expect(group(true) == [.cpu, .disk, .memory])
        s.placeItem(.battery, before: nil, shown: true)
        #expect(group(true) == [.battery, .cpu, .disk, .memory])
        s.placeItem(.cpu, before: nil, shown: false)
        #expect(group(true) == [.battery, .disk, .memory] && group(false).first == .cpu)
        #expect(Set(s.menuItems.map(\.kind)) == Set(MenuItemKind.allCases) && s.menuItems.count == MenuItemKind.allCases.count)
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
