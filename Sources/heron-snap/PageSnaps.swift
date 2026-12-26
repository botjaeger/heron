import AppKit
import HeronCore
import HeronUI
import SwiftUI

// The Heron window's Overview page in every Right now state (from this Mac's readings, edited:
// readings' initialisers are internal to HeronCore), at rest and hovered; and the Menu bar page
// with a drag under way and labels stacked above. Each render has its own settings, removed at the end.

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
    let size = CGSize(width: SettingsView.size.width - SettingsView.sidebarWidth - 10, height: SettingsView.size.height - 20)
    var suites: [String] = []
    func scratch(_ name: String) -> AppSettings {
        let suite = "app.heron.snap.pages.\(suites.count).\(name)"
        suites.append(suite)
        return AppSettings(defaults: UserDefaults(suiteName: suite)!)
    }
    // On its sheet, on the stock, as the Heron window draws it (it was drawn on the window's grey).
    func page(_ view: some View) -> some View {
        view.heronPageAlone().frame(width: size.width, height: size.height)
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
    // Every hardware issue at once: the hero's "Also …" chips run past one row and wrap.
    var many = several
    many.cpu = busy.cpu; many.cpuLowestLastMinute = busy.cpuLowestLastMinute
    many.memory?.pressure = .critical
    many.disk = disk.disk
    many.battery = battery.battery

    let plain = scratch("plain")
    let states: [(String, Snapshot)] = [("cool", base), ("hot", hot), ("busy", busy), ("fans", fans), ("disk", disk), ("battery", battery)]
    for (name, snap) in states {
        render(page(HeronOverviewPage(snapshot: snap)).environment(plain), "page-overview-\(name)")
    }
    render(page(HeronOverviewPage(snapshot: base, heroHovered: true, hoveredTile: "cpu")).environment(plain), "page-overview-cool-hovered")
    render(page(HeronOverviewPage(snapshot: hot, heroHovered: true, hoveredTile: "sensors")).environment(plain), "page-overview-hot-hovered")
    render(page(HeronOverviewPage(snapshot: battery, heroHovered: true)).environment(plain), "page-overview-battery-hovered")
    render(page(HeronOverviewPage(snapshot: disk, heroHovered: true)).environment(plain), "page-overview-disk-hovered")
    // Several states at once: the pager beside RIGHT NOW, on the second card.
    render(page(HeronOverviewPage(snapshot: many, heroPage: 1)).environment(plain), "page-overview-many-paged")

    // AI usage set up: the quick column's AI card, and its limits in Right now.
    let ai = aiPreviewService(suite: "app.heron.snap.pages.ai")
    suites.append("app.heron.snap.pages.ai")
    plain.aiUsage.cardChosen = ["codex/session", "claude-p/weekly", "opencode/monthly"]
    render(page(HeronOverviewPage(snapshot: base)).environment(plain).environment(ai), "page-overview-ai")
    render(page(HeronOverviewPage(snapshot: base, heroHovered: true)).environment(plain).environment(ai), "page-overview-ai-hovered")
    render(page(HeronOverviewPage(snapshot: several)).environment(plain).environment(ai), "page-overview-several")
    render(page(HeronOverviewPage(snapshot: many)).environment(plain), "page-overview-many")
    // AI usage hidden from the overview: no AI card, no AI state.
    let hiddenAI = scratch("hidden-ai")
    hiddenAI.setHidden(.ai, true)
    render(page(HeronOverviewPage(snapshot: base)).environment(hiddenAI).environment(ai), "page-overview-ai-hidden")
    // A custom order with a hidden section: the tiles follow it, Fans last.
    let ordered = scratch("ordered")
    ordered.setOverviewOrder([.sensors, .battery, .memory, .cpu, .network, .gpu, .disk])
    ordered.setHidden(.network, true)
    render(page(HeronOverviewPage(snapshot: base)).environment(ordered), "page-overview-order-hidden")

    // Menu bar: labels above, a drag under way (GPU dragged over Memory), and the hot preview.
    let menu = scratch("menubar")
    for k in [MenuItemKind.cpu, .gpu, .memory, .temperature, .disk] { menu.setShown(k, true) }
    menu.setStyle(.cpu, .text)
    menu.menuLabelPlacement = .above
    // Whole (taller than the window, which scrolls), so the selected item's card shows too.
    // As tall as the page is: a fixed height squeezed the AI options into each other.
    let pane = { (view: MenuBarPane) in
        view.padding(.horizontal, 24).padding(.vertical, 20).frame(width: size.width).fixedSize(horizontal: false, vertical: true)
    }
    render((pane(MenuBarPane(selected: .cpu, dragging: .gpu, over: .memory))).environment(menu), "settings-menuBar-drag-above")
    render((pane(MenuBarPane(selected: .temperature, hot: true))).environment(menu), "settings-menuBar-hot-above")
    render((pane(MenuBarPane(selected: .battery))).environment(menu), "settings-menuBar-battery")
    let besideMenu = scratch("menubar-beside")
    for k in [MenuItemKind.cpu, .gpu, .memory, .temperature, .disk, .ai] { besideMenu.setShown(k, true) }
    besideMenu.aiUsage.menuChosen = ["codex/session", "opencode/monthly"]
    besideMenu.setStyle(.cpu, .text)
    render((pane(MenuBarPane(selected: .ai))).environment(besideMenu).environment(ai), "settings-menuBar-ai-beside")
    let aboveAI = scratch("menubar-ai-above")
    for k in [MenuItemKind.cpu, .ai] { aboveAI.setShown(k, true) }
    aboveAI.setStyle(.cpu, .text)
    aboveAI.menuLabelPlacement = .above
    aboveAI.aiUsage.menuChosen = ["claude-p/weekly", "codex/session"]
    render((pane(MenuBarPane(selected: .ai))).environment(aboveAI).environment(ai), "settings-menuBar-ai-above")

    for suite in suites { UserDefaults.standard.removePersistentDomain(forName: suite) }
}
