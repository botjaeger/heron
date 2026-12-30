import AppKit
import HeronCore
import HeronUI
import SwiftUI

// The Heron window's Overview page in every Right now state (from this Mac's readings, edited:
// readings' initialisers are internal to HeronCore), whole in its window. Each render has its own
// settings, removed at the end.

/// This Mac's readings with nothing that needs a look: sensors under 60 °C, the CPU and GPU not
/// busy, the fans at rest, memory normal, the startup disk with room and the Mac plugged in.
@MainActor
private func calm(_ s: Snapshot) -> Snapshot {
    var c = s
    for i in c.sensors.indices { c.sensors[i].celsius = min(c.sensors[i].celsius, 58) }
    c.cpuLowestLastMinute = 0.1; c.gpuLowestLastMinute = 0.02
    for i in c.fans.indices { c.fans[i].rpm = c.fans[i].maxRPM > 0 ? c.fans[i].maxRPM * 0.2 : 0 }
    c.memory?.pressure = .normal
    if var disk = c.disk, let i = disk.volumes.firstIndex(where: \.isRoot) {
        disk.volumes[i].available = max(disk.volumes[i].available, disk.volumes[i].total / 3)
        c.disk = disk
    }
    c.battery?.onAC = true
    return c
}

@MainActor
func renderPages() {
    var suites: [String] = []
    func scratch(_ name: String) -> AppSettings {
        let suite = "app.heron.snap.pages.\(suites.count).\(name)"
        suites.append(suite)
        return AppSettings(defaults: UserDefaults(suiteName: suite)!)
    }
    func overview(_ name: String, _ snapshot: Snapshot, _ settings: AppSettings, ai: AIUsageService? = nil, small: Bool = false) {
        for (suffix, size) in [("", SettingsView.comfortableSize), ("-small", SettingsView.size)] where small || suffix.isEmpty {
            let view = SettingsView(route: .open(.overview), snapshot: snapshot).environment(settings)
            if let ai {
                render(view.environment(ai), "page-overview-\(name)\(suffix)", width: size.width, height: size.height)
            } else {
                render(view, "page-overview-\(name)\(suffix)", width: size.width, height: size.height)
            }
        }
    }

    let base = calm(monitor.snapshot)
    var hot = base
    for i in hot.sensors.indices where hot.sensors[i].isKnown && [.cpu, .cpuPerformance, .cpuEfficiency].contains(hot.sensors[i].group) {
        hot.sensors[i].celsius = 92
    }
    var busy = base
    if let cpu = busy.cpu { busy.cpu = CPUReading(user: 0.96, system: 0, idle: 0.04, cores: cpu.cores, loadAverage: cpu.loadAverage) }
    busy.cpuLowestLastMinute = 0.93
    var fans = base
    for i in fans.fans.indices where fans.fans[i].maxRPM > 0 { fans.fans[i].rpm = fans.fans[i].maxRPM * 0.93 }
    var disk = base
    if var d = disk.disk, let i = d.volumes.firstIndex(where: \.isRoot) {
        d.volumes[i].available = 8_200_000_000
        disk.disk = d
    }
    var battery = base
    if var b = battery.battery {
        b.present = true; b.onAC = false; b.isCharging = false; b.percent = 0.14
        battery.battery = b
    }
    var several = hot
    several.fans = fans.fans
    // Every hardware issue at once: the "Also" list at its longest.
    var many = several
    many.cpu = busy.cpu; many.cpuLowestLastMinute = busy.cpuLowestLastMinute
    many.memory?.pressure = .critical
    many.disk = disk.disk
    many.battery = battery.battery

    let plain = scratch("plain")
    let states: [(String, Snapshot)] = [("cool", base), ("hot", hot), ("busy", busy), ("fans", fans), ("disk", disk), ("battery", battery)]
    for (name, snap) in states {
        overview(name, snap, plain)
    }
    // AI usage set up: its tile, and its limits in Right now.
    let ai = aiPreviewService(suite: "app.heron.snap.pages.ai")
    suites.append("app.heron.snap.pages.ai")
    plain.aiUsage.cardChosen = ["codex/session", "claude-p/weekly", "opencode/monthly"]
    overview("ai", base, plain, ai: ai, small: true)
    overview("several", several, plain, ai: ai, small: true)
    overview("many", many, plain, ai: ai, small: true)
    // AI usage hidden from the overview: no AI tile, no AI state.
    let hiddenAI = scratch("hidden-ai")
    hiddenAI.setTileHidden(.ai, true)
    overview("ai-hidden", base, hiddenAI, ai: ai)
    // A custom order with a hidden section: the tiles follow it.
    let ordered = scratch("ordered")
    ordered.setOverviewOrder([.sensors, .battery, .memory, .cpu, .network, .gpu, .disk])
    ordered.setTileHidden(.network, true)
    overview("order-hidden", base, ordered)
    // Menu Bar with the AI limits in the menu bar, labels stacked above.
    let menu = scratch("menubar-ai")
    for k in [MenuItemKind.cpu, .ai] { menu.setShown(k, true) }
    menu.setStyle(.cpu, .text)
    menu.menuLabelPlacement = .above
    menu.aiUsage.menuChosen = ["claude-p/weekly", "codex/session"]
    render(
        SettingsView(route: SettingsRoute(.menuBar)).environment(menu).environment(ai), "settings-menuBar-ai", width: SettingsView.comfortableSize.width, height: 1_000)

    for suite in suites { UserDefaults.standard.removePersistentDomain(forName: suite) }
}
