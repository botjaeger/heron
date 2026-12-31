import SwiftUI
import Testing

@testable import HeronCore
@testable import HeronUI

/// Class: only the startup disk was watched. A second drive that ran full stayed calm on the card,
/// in the menu bar and in the overview's pill; `DriveSummary` is where every surface asks now.
@MainActor
@Suite struct DriveTests {
    func drive(_ name: String, free: UInt64, inside: Bool = true, root: Bool = false) -> VolumeReading {
        VolumeReading(
            name: name, path: root ? "/" : "/Volumes/\(name)", total: 500_000_000_000, available: free * 1_000_000_000, isInternal: inside, format: "APFS")
    }

    func snapshot(_ drives: [VolumeReading]) -> Snapshot {
        var s = Snapshot()
        s.disk = DiskReading(volumes: drives, readBytesPerSecond: 0, writeBytesPerSecond: 0)
        return s
    }

    @Test func anyDriveThatIsNearlyFullWarns() {
        let s = snapshot([drive("HD", free: 300, root: true), drive("Backup", free: 5, inside: false)])
        #expect(OverviewSection.isHot(.disk, in: s))
        #expect(DriveSummary.main(s)?.name == "Backup" && DriveSummary.fullText(s) == "Backup nearly full")
        let both = snapshot([drive("HD", free: 6, root: true), drive("Backup", free: 5)])
        #expect(DriveSummary.fullText(both) == "2 drives nearly full")
        #expect(DriveSummary.fullText(snapshot([drive("HD", free: 6, root: true)])) == "Disk nearly full")
        let calm = snapshot([drive("HD", free: 300, root: true), drive("Backup", free: 100)])
        #expect(!OverviewSection.isHot(.disk, in: calm) && DriveSummary.main(calm)?.name == "HD")
    }

    /// A disk image is always full and nothing can be done about it.
    @Test func aDriveThatCannotBeWrittenToNeverWarns() {
        var image = drive("Installer", free: 0, inside: false)
        #expect(Warnings.isNearlyFull(image))
        image.isReadOnly = true
        #expect(!Warnings.isNearlyFull(image))
    }

    @Test func theCardHasTheChosenDrivesAndEachFullOne() {
        let all = [
            drive("HD", free: 300, root: true), drive("Data", free: 200), drive("Stick", free: 100, inside: false), drive("Films", free: 90), drive("Old", free: 80),
        ]
        func card(_ drives: [VolumeReading], _ choices: [String: Bool] = [:]) -> [String] { DriveSummary.onCard(snapshot(drives), choices).map(\.name) }
        #expect(card(all) == ["HD", "Data", "Films"])  // inside the Mac, three at most
        #expect(card(all, ["/Volumes/Stick": true, "/Volumes/Data": false]) == ["HD", "Stick", "Films"])
        var full = all
        full[4].available = 1_000_000_000
        #expect(card(full) == ["HD", "Data", "Old"])  // a full drive takes the place of another
        #expect(card(full, ["/Volumes/Old": false]) == ["HD", "Data", "Films"])  // but not when it is off
        #expect(card(Array(all.prefix(2)), ["/": false, "/Volumes/Data": false]) == ["HD"])  // never empty
        #expect(DriveSummary.count(3, of: 5) == "3 of 5 drives" && DriveSummary.count(2, of: 2) == "2 drives")
    }

    /// Class: a drive that was turned off came back on every surface when it was nearly full.
    @Test func aDriveThatIsOffShowsNowhereAlsoWhenItIsFull() {
        let all = [drive("HD", free: 300, root: true), drive("Backup", free: 5)]
        let settings = AppSettings(defaults: scratchDefaults("drives-off"))
        #expect(RightNow.states(snapshot(all), settings: settings)[0].title == "Backup nearly full")
        settings.setDriveInOverview(all[1], false)
        let s = snapshot(all).showing(settings.overviewDrives)
        #expect(s.disk?.volumes.map(\.name) == ["HD"] && !OverviewSection.isHot(.disk, in: s) && StatusPill.issues(s).isEmpty)
        #expect(RightNow.states(snapshot(all), settings: settings)[0].kind == .cool)
        #expect(OverviewTiles.tile(.part(.disk), snapshot(all), settings, nil)?.value == "300 GB")
        let page = DetailPageModel.make(.disk, snapshot(all), settings)
        #expect(page?.about == "300 GB free of 500 GB" && page?.blocks.first { $0.title == "Volumes" }?.rows.count == 1)
        settings.setDriveInOverview(all[1], true)
        settings.setDriveInOverview(all[0], false)
        #expect(DriveSummary.main(snapshot(all).showing(settings.overviewDrives))?.name == "Backup")  // without the startup disk
    }

    @Test func theMenuBarHasAnItemForEachChosenDrive() {
        let s = AppSettings(defaults: scratchDefaults("drives"))
        for item in s.menuItems { s.setShown(item.kind, item.kind == .disk) }
        let all = [drive("HD", free: 300, root: true), drive("Backup", free: 5, inside: false)]
        func label(_ drives: [VolumeReading]) -> MenuBarLabel { MenuBarLabel(snapshot: snapshot(drives), history: MetricHistory(), settings: s) }
        #expect(label(all).spokenValue == "Startup disk 300 GB free" && label(all).segments.map(\.labelWord) == ["DISK"])
        #expect(!label(all).isWarning)  // the red of another drive
        s.setDriveInMenuBar(all[1], true, among: all)
        #expect(label(all).spokenValue == "Startup disk 300 GB free, Backup 5 GB free")
        #expect(label(all).segments.map(\.labelWord) == ["HD", "Backup"] && label(all).segments.map(\.isWarning) == [false, true])
        #expect(Set(label(all).segments.map(\.identity)).count == 2)
        #expect(label(Array(all.prefix(1))).spokenValue == "Startup disk 300 GB free")  // unplugged
        s.setDriveInMenuBar(all[1], false, among: all)
        #expect(s.menuDrives.isEmpty && label(all).segments.map(\.labelWord) == ["DISK"])
    }

    @Test func aLongNameDoesNotFillTheMenuBar() {
        #expect(DriveSummary.menuTag(drive("Backup", free: 1)) == "Backup")
        #expect(DriveSummary.menuTag(drive("Project archive 2026", free: 1)).count == 12)
    }
}
