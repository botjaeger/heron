import Foundation
import Testing

@testable import HeronCore
@testable import HeronUI

/// The Heron window (D8, B6–B7): its routes, its sidebar, and the hardware pages built from the
/// panels' own helpers, with no placeholders.
@MainActor
@Suite struct HeronWindowTests {
    func snapshot(fans: [Double] = [1_200, 1_200], battery: Bool = true) -> Snapshot {
        var s = Snapshot()
        s.cpu = CPUReading(
            user: 0.2, system: 0.1, idle: 0.7,
            cores: [CoreLoad(id: 0, kind: .efficiency, load: 0.1), CoreLoad(id: 1, kind: .efficiency, load: 0.2), CoreLoad(id: 2, kind: .performance, load: 0.5)],
            loadAverage: [1, 2, 3])
        s.disk = DiskReading(
            volumes: [
                VolumeReading(name: "HD", path: "/", total: 1_000_000_000_000, available: 312_000_000_000, isInternal: true, format: "APFS"),
                VolumeReading(name: "Backup", path: "/Volumes/Backup", total: 2_000_000_000_000, available: 1_400_000_000_000, isInternal: false, format: "APFS"),
            ],
            readBytesPerSecond: 1e6, writeBytesPerSecond: 0)
        s.fans = fans.enumerated().map { Fan(id: $0.offset, name: "Fan \($0.offset)", rpm: $0.element, minRPM: 0, maxRPM: 6_000) }
        if battery { s.battery = BatteryReading(present: true, percent: 0.7, isCharging: false, onAC: true) }
        s.sensors = [Sensor(id: "c", name: "CPU 1", group: .cpu, celsius: 50, isKnown: true)]
        return s
    }

    /// "Open Heron" opens Overview, "Open in Heron" its section's page (the AI panel's: AI usage),
    /// ⌘, still opens Settings › General, and General, Overview and Updates light the Settings row.
    @Test func routesOpenTheirPages() {
        #expect(SettingsRoute.home.page == .overview)
        for part in HeronPage.hardware { #expect(SettingsRoute.page(part).page == .section(part)) }
        #expect(SettingsRoute.page(.ai).page == .pane(.aiUsage))
        #expect(SettingsRoute(.general).page == .pane(.general))
        #expect(SettingsRoute.overview(.disk).page == .pane(.overview))
        for pane in HeronPage.settingsPanes { #expect(HeronPage.pane(pane).sidebarRow == .pane(.general)) }
        for pane in [SettingsPane.aiUsage, .menuBar, .alerts] { #expect(HeronPage.pane(pane).sidebarRow == .pane(pane)) }
        // Every pane is still reachable: on its own page or in the Settings page's control.
        #expect(Set(SettingsPane.allCases) == Set(HeronPage.settingsPanes + [.aiUsage, .menuBar, .alerts]))
        #expect(!HeronPage.hardware.contains(.ai))
    }

    /// Battery is in the sidebar only on a Mac that has one.
    @Test func sidebarHidesPagesWithoutAReading() {
        #expect(SettingsSidebar.hardware(snapshot()).contains(.battery))
        #expect(!SettingsSidebar.hardware(snapshot(battery: false)).contains(.battery))
        #expect(DetailPageModel.make(.battery, snapshot(battery: false), AppSettings(defaults: scratchDefaults("page-battery"))) == nil)
    }

    /// The Disk panel's startup volume no longer repeats the free space its hero shows; other
    /// volumes keep theirs. The Storage page shows free once (its big number), volumes as used.
    @Test func freeSpaceIsShownOnce() {
        let s = snapshot()
        let root = s.disk!.volumes[0], backup = s.disk!.volumes[1]
        #expect(DiskSection.volumeFree(root, in: s) == nil)
        #expect(DiskSection.volumeFree(backup, in: s) == Format.diskBytes(backup.available))
        let model = DetailPageModel.make(.disk, s, AppSettings(defaults: scratchDefaults("page-disk")))!
        let free = Format.diskBytes(root.available)
        let mentions = [model.big] + model.stats.map(\.value) + model.listRows.map(\.value)
        #expect(mentions.filter { $0.contains(free) }.count == 1, "\(mentions)")
        // Its size, as Memory shows what is installed: the startup disk's, and each volume's.
        #expect(model.stats.first?.key == "Capacity" && model.stats.first?.value == Format.diskBytes(root.total))
        for row in model.listRows {
            let volume = s.disk!.volumes.first { $0.name == row.key }!
            // Its total once: "691 of 995 GB used", never "… of 995 GB used of 995 GB".
            let total = Format.diskBytes(volume.total)
            #expect(row.value.components(separatedBy: " of \(total)").count == 2, "\(row.value)")
        }
    }

    /// The fans card: Near max / Running / Idle by `Warnings`; none without fans.
    @Test func fansStateFollowsWarnings() {
        func fans(_ rpm: Double) -> [Fan] { [Fan(id: 0, name: "F", rpm: rpm, minRPM: 0, maxRPM: 6_000)] }
        #expect(FanSummary.state([]) == nil)
        #expect(FanSummary.state(fans(5_700)) == .nearMax)
        #expect(FanSummary.state(fans(3_000)) == .running)
        #expect(FanSummary.state(fans(1_200)) == .idle)
        #expect(FanSummary.state(fans(0)) == .idle)
        let settings = AppSettings(defaults: scratchDefaults("page-sensors"))
        let with = DetailPageModel.make(.sensors, snapshot(), settings)!
        #expect(with.stats.first { $0.key == "Fans" }?.fans.count == 2)
        let without = DetailPageModel.make(.sensors, snapshot(fans: []), settings)!
        #expect(!without.stats.contains { $0.key == "Fans" })
    }

    /// Memory: Used says how much is installed beside it.
    @Test func memoryPageShowsInstalledMemory() {
        var s = snapshot()
        let gb: UInt64 = 1_073_741_824
        s.memory = MemoryReading(total: 36 * gb, app: 14 * gb, wired: 5 * gb, compressed: 7 * gb, cached: 6 * gb, free: 4 * gb, swapUsed: gb, pressure: .normal)
        let model = DetailPageModel.make(.memory, s, AppSettings(defaults: scratchDefaults("page-memory")))!
        #expect(model.stats.first { $0.key == "Used" }?.note == "of \(Format.bytes(36 * gb)) installed")
    }

    /// Processor: both core kinds chart as two series, cores are named E1, E2, P1.
    @Test func processorPageNamesEachCore() {
        let s = snapshot()
        #expect(DetailPageModel.coreNames(s.cpu!.cores) == ["E1", "E2", "P1"])
        let model = DetailPageModel.make(.cpu, s, AppSettings(defaults: scratchDefaults("page-cpu")))!
        #expect(model.series.map(\.title) == ["Performance cores", "Efficiency cores"])
        #expect(model.showsCores)
    }

    /// Each core follows the page's range: a minute is 60 values, an hour of seconds still draws.
    @Test func eachCoreFollowsTheRange() {
        var history = MetricHistory()
        var s = snapshot()
        let start = Date()
        for i in 0..<900 {
            s.date = start.addingTimeInterval(Double(i))
            history.record(s)
        }
        #expect(history.coreSeries(2, seconds: 60, points: 60).count == 60)
        #expect(history.coreSeries(2, seconds: 60).last == 0.5)
        // Ten minutes: 600 seconds into 60 points; an hour reads the 10 s tier (90 values so far).
        #expect(history.coreSeries(2, seconds: 600, points: 60).count == 60)
        #expect(history.coreSeries(2, seconds: 3600, points: 400).count == 90)
        #expect(history.coreSeconds == 900)
        #expect(history.coreSeries(9, seconds: 60).isEmpty)
    }
}

/// The Heron window opens at its comfortable size where the screen holds it, never under its
/// smallest; the Overview's tiles follow the page's width.
@Suite struct WindowSizeTests {
    @Test func theWindowOpensAsLargeAsTheScreenAllows() {
        #expect(SettingsView.openingSize(on: CGSize(width: 2560, height: 1600)) == SettingsView.comfortableSize)
        let laptop = SettingsView.openingSize(on: CGSize(width: 1280, height: 775))
        #expect(laptop.width <= 1280 - 40 && laptop.height <= 775 - 60)
        #expect(laptop.width >= SettingsView.size.width && laptop.height >= SettingsView.size.height)
        #expect(SettingsView.openingSize(on: CGSize(width: 800, height: 600)) == SettingsView.size)
        #expect(SettingsView.openingSize(on: nil) == SettingsView.comfortableSize)
    }

    @Test func tilesFollowThePageWidth() {
        // The window's smallest page (900 − sidebar − padding) and its comfortable one.
        #expect(AtAGlance.columns(SettingsView.size.width - SettingsView.sidebarWidth - 60) == 3)
        #expect(AtAGlance.columns(SettingsView.comfortableSize.width - SettingsView.sidebarWidth - 60) == 4)
        #expect(AtAGlance.columns(500) == 2)
    }
}
