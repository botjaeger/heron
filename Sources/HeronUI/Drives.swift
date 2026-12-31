import HeronCore
import SwiftUI

/// The drives. The card, the panel, the pages, the menu bar and the warnings all take them from
/// here, so a second drive that runs full is red wherever a drive shows.
enum DriveSummary {
    /// How many drives the overview's card has room for.
    static let cardLimit = 3

    /// The drives of every surface but the menu bar, which has a list of its own: all but the ones the
    /// user turned off, also when those are nearly full. With all of them off, the startup disk.
    static func listed(_ s: Snapshot, _ choices: [String: Bool]) -> [VolumeReading] {
        let all = (s.disk?.volumes ?? []).filter { choices[$0.path] ?? true }
        return all.isEmpty ? s.rootVolume.map { [$0] } ?? [] : all
    }

    /// The drives of the overview: the ones that are on (at first every one inside the Mac), and an
    /// external one that is nearly full. With none of them, the first of the list.
    static func watched(_ s: Snapshot, _ choices: [String: Bool]) -> [VolumeReading] {
        let on = listed(s, choices), all = on.filter { isChosen($0, choices) || Warnings.isNearlyFull($0) }
        return all.isEmpty ? Array(on.prefix(1)) : all
    }

    static func isChosen(_ v: VolumeReading, _ choices: [String: Bool]) -> Bool { choices[v.path] ?? (v.isInternal || v.isRoot) }

    /// The ones with room on the card, in their own order. A drive that is nearly full goes first for a place.
    static func onCard(_ s: Snapshot, _ choices: [String: Bool]) -> [VolumeReading] {
        let all = watched(s, choices)
        let places = Set((all.filter { Warnings.isNearlyFull($0) } + all.filter { !Warnings.isNearlyFull($0) }).prefix(cardLimit).map(\.path))
        return all.filter { places.contains($0.path) }
    }

    static func nearlyFull(_ s: Snapshot) -> [VolumeReading] { (s.disk?.volumes ?? []).filter { Warnings.isNearlyFull($0) } }

    /// The one drive of a place that shows one number: the first that is nearly full, else the startup disk, else the first.
    static func main(_ s: Snapshot) -> VolumeReading? { nearlyFull(s).first ?? s.rootVolume ?? s.disk?.volumes.first }

    /// "Disk nearly full" with one drive, else "Backup nearly full" or "2 drives nearly full".
    static func fullText(_ s: Snapshot) -> String {
        let full = nearlyFull(s)
        if full.count > 1 { return "\(full.count) drives nearly full" }
        guard let one = full.first, (s.disk?.volumes.count ?? 0) > 1 else { return "Disk nearly full" }
        return "\(one.name) nearly full"
    }

    /// "2 drives", or "3 of 6 drives" when the card has not all of them.
    static func count(_ shown: Int, of all: Int) -> String { shown < all ? "\(shown) of \(all) drives" : "\(shown) drives" }

    /// The drives the menu bar item shows, as the paths the user chose. Empty: the startup disk, as
    /// ever. A chosen drive that is not there is left out.
    static func inMenuBar(_ s: Snapshot, _ chosen: [String]) -> [VolumeReading] { (s.disk?.volumes ?? []).filter { chosen.contains($0.path) } }

    /// A drive's name as a menu bar label: long ones are cut, so that one name cannot fill the bar.
    static func menuTag(_ v: VolumeReading) -> String { v.name.count > 12 ? "\(v.name.prefix(11))…" : v.name }
}

extension Snapshot {
    /// These readings without the drives the user turned off: what the popover, the panels and the pages draw.
    func showing(_ drives: [String: Bool]) -> Snapshot {
        var shown = self
        shown.disk?.volumes = DriveSummary.listed(self, drives)
        return shown
    }
}

/// The names of the parts, for the overview's cards and the panels' subtitles.
enum PartNames {
    // "M3 Max", not "Apple M3 Max": this Mac's chip is Apple's.
    static var cpu: String { "\(SystemInfo.shortChip(SystemInfo.chipName)) · \(SystemInfo.logicalCores) cores" }

    static func gpu(_ s: Snapshot) -> String {
        [SystemInfo.shortChip(SystemInfo.chipName), s.gpu?.cores.map { "\($0) cores" }].compactMap { $0 }.joined(separator: " · ")
    }

    static func network(_ s: Snapshot) -> String { [s.network?.interfaceKind, s.network?.interface].compactMap { $0 }.joined(separator: " · ") }

    /// "14 sensors · 2 fans".
    static func sensors(_ s: Snapshot, hideUnknown: Bool) -> String {
        let sensors = s.sensors.filter { $0.isKnown || !hideUnknown }.count, fans = s.fans.count
        return "\(sensors) sensors" + (fans == 0 ? "" : " · \(fans) fan\(fans == 1 ? "" : "s")")
    }
}

/// One drive: its name, where it is, the free space and a bar. In the panel also its format and size.
struct DriveLine: View {
    var volume: VolumeReading
    var inPanel = false

    private var place: String { volume.isInternal ? "internal" : "external" }
    private var full: Bool { Warnings.isNearlyFull(volume) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(volume.name).fontWeight(.semibold).foregroundStyle(Color.primary).truncationMode(.middle)
                if !inPanel { Text(place).foregroundStyle(Theme.muted).fixedSize() }
                Spacer(minLength: 8)
                Text("\(Format.diskBytes(volume.available)) free").fontWeight(.semibold).foregroundStyle(Warnings.color(volume: volume)).monospacedDigit().fixedSize()
            }
            .font(.system(size: inPanel ? 13 : 12)).lineLimit(1)
            Meter(fraction: volume.usedFraction, color: full ? Theme.warning : OverviewPart.disk.color)
            if inPanel {
                HStack(spacing: 8) {
                    Text("\(place.capitalized) · \(volume.format)" + (volume.isRoot ? " · startup disk" : "")).lineLimit(1)
                    Spacer(minLength: 8)
                    Text("of \(Format.diskBytes(volume.total))").monospacedDigit().fixedSize()
                }
                .font(.system(size: 11)).foregroundStyle(Theme.muted)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
