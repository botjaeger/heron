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
    /// ⌘, still opens Settings › General, and General and Updates light the Settings row.
    @Test func routesOpenTheirPages() {
        #expect(SettingsRoute.home.page == .overview)
        for part in HeronPage.hardware { #expect(SettingsRoute.page(part).page == .section(part)) }
        #expect(SettingsRoute.page(.ai).page == .pane(.aiUsage))
        #expect(SettingsRoute(.general).page == .pane(.general))
        // A section's options are on its own page, on its Settings side: every hardware page has one.
        for part in HeronPage.hardware {
            let route = SettingsRoute.options(part)
            #expect(route.page == .section(part) && route.edits, "\(part)")
        }
        #expect(SettingsRoute.options(.ai) == .aiUsageSettings && !SettingsRoute.page(.cpu).edits)
        #expect(HeronPage.settingsPanes == [.general, .updates])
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
    /// volumes keep theirs. The Storage page shows free once (over its title), volumes as used.
    @Test func freeSpaceIsShownOnce() {
        let s = snapshot()
        let root = s.disk!.volumes[0], backup = s.disk!.volumes[1]
        #expect(DiskSection.volumeFree(root, in: s) == nil)
        #expect(DiskSection.volumeFree(backup, in: s) == Format.diskBytes(backup.available))
        let model = DetailPageModel.make(.disk, s, AppSettings(defaults: scratchDefaults("page-disk")))!
        let free = Format.diskBytes(root.available)
        let volumes = model.blocks.first { $0.title == "Volumes" }!.rows.map(\.row)
        let mentions = [model.about] + model.readings.map(\.value) + volumes.map(\.value)
        #expect(mentions.filter { $0.contains(free) }.count == 1, "\(mentions)")
        // Its size, as Memory shows what is installed: the startup disk's, and each volume's.
        #expect(model.about.hasSuffix("of \(Format.diskBytes(root.total))"))
        #expect(volumes.count == 2)
        for row in volumes {
            let volume = s.disk!.volumes.first { $0.name == row.key }!
            // Its total once: "691 of 995 GB used", never "… of 995 GB used of 995 GB".
            let total = Format.diskBytes(volume.total)
            #expect(row.value.components(separatedBy: " of \(total)").count == 2, "\(row.value)")
        }
    }

    /// The fans reading: Near max / Running / Idle by `Warnings`; none without fans.
    @Test func fansStateFollowsWarnings() {
        func fans(_ rpm: Double) -> [Fan] { [Fan(id: 0, name: "F", rpm: rpm, minRPM: 0, maxRPM: 6_000)] }
        #expect(FanSummary.state([]) == nil)
        #expect(FanSummary.state(fans(5_700)) == .nearMax)
        #expect(FanSummary.state(fans(3_000)) == .running)
        #expect(FanSummary.state(fans(1_200)) == .idle)
        #expect(FanSummary.state(fans(0)) == .idle)
        let settings = AppSettings(defaults: scratchDefaults("page-sensors"))
        let with = DetailPageModel.make(.sensors, snapshot(), settings)!
        let reading = with.readings.first { $0.key == "Fans" }
        // The menu bar's number (every fan's average), its state, and both fans' histories as one.
        #expect(reading?.value == Format.rpm(1_200) && reading?.note == "Idle · average of 2" && reading?.sources.count == 2)
        #expect(with.blocks.first { $0.title == "Fans" }?.rows.compactMap(\.fan).count == 2)
        let without = DetailPageModel.make(.sensors, snapshot(fans: []), settings)!
        #expect(!without.readings.contains { $0.key == "Fans" } && !without.blocks.contains { $0.title == "Fans" })
    }

    /// Memory: Used says how much is installed beside it.
    @Test func memoryPageShowsInstalledMemory() {
        var s = snapshot()
        let gb: UInt64 = 1_073_741_824
        s.memory = MemoryReading(total: 36 * gb, app: 14 * gb, wired: 5 * gb, compressed: 7 * gb, cached: 6 * gb, free: 4 * gb, swapUsed: gb, pressure: .normal)
        let model = DetailPageModel.make(.memory, s, AppSettings(defaults: scratchDefaults("page-memory")))!
        let used = model.readings.first { $0.key == "Used" }
        #expect(used?.note == "of \(Format.bytes(36 * gb)) installed")
        // Kept as a share, drawn in bytes: the chart's full height is what is installed.
        #expect(used?.factor == Double(36 * gb) && used?.top == Double(36 * gb))
        // The parts of the stacked bar are all of it.
        let parts = model.blocks.first { $0.content == .split }?.rows.compactMap(\.fraction) ?? []
        #expect(parts.count == 5 && abs(parts.reduce(0, +) - 1) < 0.001)
    }

    /// Processor: each core kind is drawn with the other beside it, cores are named E1, E2, P1.
    @Test func processorPageNamesEachCore() {
        let s = snapshot()
        #expect(DetailPageModel.coreNames(s.cpu!.cores) == ["E1", "E2", "P1"])
        let model = DetailPageModel.make(.cpu, s, AppSettings(defaults: scratchDefaults("page-cpu")))!
        #expect(model.focus(nil, s)?.lead.name == "All cores" && model.focus(nil, s)?.second == nil)
        #expect(model.focus(.reading("Performance"), s)?.second?.name == "Efficiency")
        #expect(DetailPageModel.coreGroups(s.cpu!.cores).map(\.places) == [[0, 1], [2]])
        // A core draws its own history; one this Mac does not have, or with the cores off, the first reading.
        #expect(model.focus(.core(2), s)?.lead.name == "Performance core P1" && model.focus(.core(2), s)?.lead.core == 2)
        #expect(model.focus(.core(9), s)?.lead.name == "All cores")
        // "Each core" is the page's switch too, not only its panel's.
        let off = AppSettings(defaults: scratchDefaults("page-cpu-cores-off"))
        off.showCores = false
        let bare = DetailPageModel.make(.cpu, s, off)!
        #expect(!bare.blocks.contains { $0.content == .cores } && bare.focus(.core(2), s)?.lead.name == "All cores")
    }

    /// Every hardware page: a reading is in the strip once and draws a history of its own; a row's
    /// history can be put in the chart; the faint second line is a reading of the same page and unit.
    @Test func everyReadingDrivesTheChartOnce() {
        var s = snapshot()
        let gb: UInt64 = 1_073_741_824
        s.memory = MemoryReading(
            total: 36 * gb, app: 14 * gb, wired: 5 * gb, compressed: 7 * gb, cached: 6 * gb, free: 4 * gb, swapUsed: gb, pressure: .normal, pressurePercent: 0.4)
        s.gpu = GPUReading(device: 0.3, renderer: 0.3, tiler: 0.1)
        s.network = NetworkReading(interface: "en0", interfaceKind: "Wi-Fi", localIP: "10.0.0.2", downBytesPerSecond: 5e5, upBytesPerSecond: 1e5, sessionDown: 1, sessionUp: 1)
        s.power = PowerReading(cpu: 3, gpu: 1, ane: 0, dram: 1, display: 1)
        s.battery?.watts = 12; s.battery?.maxCapacityFraction = 0.9; s.battery?.cycleCount = 100
        let settings = AppSettings(defaults: scratchDefaults("page-readings"))
        for part in HeronPage.hardware {
            guard let model = DetailPageModel.make(part, s, settings) else { Issue.record("\(part)"); continue }
            #expect(model.readings.count > 1, "\(part)")
            #expect(Set(model.readings.map(\.key)).count == model.readings.count, "\(part)")
            #expect(Set(model.readings.map(\.sources)).count == model.readings.count, "\(part)")
            for reading in model.readings {
                #expect(!reading.sources.isEmpty && !reading.value.isEmpty, "\(part) \(reading.key)")
                let focus = model.focus(.reading(reading.key), s)
                #expect(focus?.lead.sources == reading.sources, "\(part) \(reading.key)")
                if let beside = reading.beside {
                    let other = model.readings.first { $0.key == beside }
                    #expect(other?.unit == reading.unit && focus?.second?.name == beside, "\(part) \(reading.key)")
                }
            }
            for item in model.blocks.flatMap(\.rows).compactMap(\.row.history) {
                #expect(model.focus(.row(item), s)?.lead.sources == [item.source], "\(part) \(item.title)")
            }
        }
    }

    /// Several fans draw as one line, aligned on the newest values.
    @Test func severalHistoriesDrawAsTheirAverage() {
        #expect(PageChart.average([[1, 2, 3]]) == [1, 2, 3])
        #expect(PageChart.average([[9, 10, 20], [20, 40]]) == [15, 30])
        #expect(PageChart.average([]).isEmpty && PageChart.average([[1], []]).isEmpty)
    }

    /// The Settings side: every hardware page has its menu bar item, the card's place counts the
    /// cards drawn, and the readings go to two rows where one is too narrow for them.
    @Test func theSettingsSideNamesItsPlaces() {
        for part in HeronPage.hardware { #expect(!HeronPage.menuItems(part).isEmpty, "\(part)") }
        #expect(HeronPage.menuItems(.sensors) == [.temperature, .fans])
        // Each menu bar item is on exactly one page.
        #expect(Set(OverviewPart.allCases.flatMap(HeronPage.menuItems)) == Set(MenuItemKind.allCases))
        #expect(OverviewPart.allCases.flatMap(HeronPage.menuItems).count == MenuItemKind.allCases.count)
        #expect(PageOptions.place(.gpu, in: [.cpu, .gpu, .memory]) == "Card 2 of 3 in the dropdown")
        #expect(PageOptions.place(.disk, in: [.cpu, .gpu]) == "Not in the dropdown")
        #expect(ReadingStrip.perRow(6, width: 1_090) == 6 && ReadingStrip.perRow(6, width: 642) == 3 && ReadingStrip.perRow(5, width: 600) == 3)
        #expect(WeightedColumns.widths(320, weights: [2, 1], spacing: 20) == [200, 100])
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
