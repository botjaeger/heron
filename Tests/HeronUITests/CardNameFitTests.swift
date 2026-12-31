import AppKit
import SwiftUI
import Testing

@testable import HeronCore
@testable import HeronUI

/// Keeps a size a view was given.
@MainActor private final class SizeBox {
    var value: CGFloat = 0
    func keep(_ value: CGFloat) -> Color {
        self.value = value
        return .clear
    }
}

/// Ledger: a card's part name cut although the row had room ("M3 Max · 30…", "Wi-Fi · e…"): the
/// small line beside it took an even share of the row.
@MainActor
@Suite struct CardNameFitTests {
    /// The card as the popover draws it, 336 pt wide.
    func card(_ part: OverviewPart, _ s: Snapshot, _ tag: String) -> some View {
        OverviewSection(snapshot: s, only: part)
            .environment(Monitor()).environment(AppSettings(defaults: scratchDefaults(tag))).environment(AppServices())
            .frame(width: 336)
    }

    func titleWidth(_ part: OverviewPart, _ s: Snapshot, _ tag: String) -> CGFloat {
        let box = SizeBox()
        let view = card(part, s, tag).overlayPreferenceValue(CardTitleAnchor.self) { anchor in
            GeometryReader { geo in
                box.keep(anchor.map { geo[$0].width } ?? 0)
            }
        }
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        return box.value
    }

    /// The icon tile, its gap and the whole name.
    func needed(_ name: String) -> CGFloat { 26 + 8 + NSHostingView(rootView: Text(name).font(.system(size: 11)).monospacedDigit().fixedSize()).fittingSize.width }

    func network(_ kind: String, _ interface: String, rate: Double) -> Snapshot {
        var s = Snapshot()
        s.network = NetworkReading(
            interface: interface, interfaceKind: kind, localIP: nil, downBytesPerSecond: rate, upBytesPerSecond: rate, sessionDown: 0, sessionUp: 0)
        return s
    }

    @Test func theNameOfThePartIsWhole() {
        var s = Snapshot()
        s.gpu = GPUReading(device: 1, renderer: nil, tiler: nil, name: nil, cores: 80)
        #expect(titleWidth(.gpu, s, "name-gpu") >= needed(PartNames.gpu(s)) - 0.5)
        let wifi = network("Wi-Fi", "en0", rate: 999_000_000)
        #expect(titleWidth(.network, wifi, "name-wifi") >= needed("Wi-Fi · en0") - 0.5)
        // Too long with its interface: the kind alone, whole.
        let bridge = network("Thunderbolt Bridge", "bridge100", rate: 999_000_000)
        #expect(titleWidth(.network, bridge, "name-bridge") >= needed("Thunderbolt Bridge") - 0.5)
    }

    /// The page is as tall as it says: more room than it draws is a blank band over and under the cards.
    @Test func theDropdownFillsTheHeightItAsksFor() {
        var s = network("Wi-Fi", "en0", rate: 1_000_000)
        s.cpu = CPUReading(user: 0.3, system: 0.1, idle: 0.6, cores: [], loadAverage: [])
        s.gpu = GPUReading(device: 0.5, renderer: nil, tiler: nil, name: nil, cores: 30)
        s.memory = MemoryReading(
            total: 36_000_000_000, app: 9_000_000_000, wired: 0, compressed: 0, cached: 0, free: 5_000_000_000, swapUsed: 0, pressure: .normal, pressurePercent: 0.3)
        s.disk = DiskReading(
            volumes: [VolumeReading(name: "HD", path: "/", total: 1_000_000_000_000, available: 300_000_000_000, isInternal: true, format: "APFS")],
            readBytesPerSecond: 0, writeBytesPerSecond: 0)
        s.fans = [Fan(id: 0, name: "Fan", rpm: 3_000, minRPM: 0, maxRPM: 7_000)]
        s.battery = BatteryReading(present: true, percent: 0.8, isCharging: false, onAC: true)
        s.sensors = [Sensor(id: "c", name: "CPU 1", group: .cpu, celsius: 50, isKnown: true)]
        let box = SizeBox()
        let view = PopoverView(kind: .overview, snapshot: s).background { GeometryReader { geo in box.keep(geo.size.height) } }
            .environment(Monitor()).environment(AppSettings(defaults: scratchDefaults("name-page"))).environment(AppServices())
        let host = NSHostingView(rootView: view)
        let asked = host.fittingSize
        host.frame = NSRect(origin: .zero, size: asked)
        host.layoutSubtreeIfNeeded()
        #expect(asked.height > 300 && abs(box.value - asked.height) < 1, "asks for \(asked.height), draws \(box.value)")
    }
}
