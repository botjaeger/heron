import AppKit
import HeronCore
import HeronUI
import SwiftUI

// The website's real renders (`site/img`): the overview popover, each card's panel and the AI
// usage panel, from calm readings with no process list and the example AI accounts, never the
// maintainer's own data (docs.md › Website). `site-cards.json` holds each card's frame in the
// popover render, in points (`samples`: the readings each frame shows), so the page opens a card's panel when it is pointed at.

@MainActor
func renderSite() {
    var s = monitor.snapshot
    for i in s.sensors.indices { s.sensors[i].celsius = min(s.sensors[i].celsius, 58) }
    s.cpuLowestLastMinute = 0.1; s.gpuLowestLastMinute = 0.02
    for i in s.fans.indices { s.fans[i].rpm = s.fans[i].maxRPM > 0 ? s.fans[i].maxRPM * 0.2 : 0 }
    s.memory?.pressure = .normal
    if var disk = s.disk, let i = disk.volumes.firstIndex(where: \.isRoot) {
        disk.volumes[i].available = max(disk.volumes[i].available, disk.volumes[i].total / 3)
        disk.volumes = [disk.volumes[i]]
        s.disk = disk
    }
    s.battery?.onAC = true
    s.topCPU = []; s.topMemory = []
    // An example private address, never this Mac's.
    s.network?.localIP = "192.168.1.20"

    let suite = "app.heron.snap.site"
    let example = aiPanelService(UserDefaults(suiteName: suite)!)
    // The AI card shows the limits the user picks: pick some of the example accounts' for the page.
    let before = settings.aiUsage
    settings.aiUsage.cardChosen = ["claude-p/weekly", "codex/session", "opencode/monthly"]
    defer { settings.aiUsage = before }

    // Ten minutes of sample readings, one a second: a seeded random walk around the calm reading,
    // so every run draws the same frames. The page's loop: `frames` of them, `gap` seconds apart.
    var rng = SeededRandom(seed: 17)
    func walk(_ v: Double, _ lo: Double, _ hi: Double, _ d: Double) -> Double { min(hi, max(lo, v + (rng.next() - 0.5) * d)) }
    var cpu = 0.3, gpu = 0.25, app = 0.35, down = 2.0, up = 0.3, read = 1.5, write = 3.0, heat = 54.0, fan = 0.2
    var loads = (s.cpu?.cores ?? []).map { _ in 0.3 }
    let now = Date(), seconds = 600, frames = 8, gap = 4
    var readings: [Snapshot] = []
    for i in 0..<seconds {
        var r = s
        r.date = now.addingTimeInterval(Double(i - seconds + 1))
        cpu = walk(cpu, 0.08, 0.75, 0.12); gpu = walk(gpu, 0.04, 0.6, 0.1); app = walk(app, 0.28, 0.45, 0.02)
        down = walk(down, 0.05, 40, 4); up = walk(up, 0.02, 6, 0.8); read = walk(read, 0, 30, 4); write = walk(write, 0, 40, 5)
        heat = walk(heat, 48, 58, 1.2); fan = walk(fan, 0.15, 0.3, 0.02)
        loads = loads.map { walk($0, 0.02, 1, 0.3) }
        if var c = r.cpu {
            c.user = cpu * 0.8; c.system = cpu * 0.2; c.idle = 1 - cpu
            for k in c.cores.indices { c.cores[k].load = loads[k] }
            // The load that goes with these cores, never this Mac's own (a build's 95 beside 41%).
            let load = cpu * Double(max(1, c.cores.count))
            c.loadAverage = [load, load * 0.9, load * 0.8]
            r.cpu = c
        }
        if var g = r.gpu {
            g.device = gpu
            if g.renderer != nil { g.renderer = gpu * 0.95 }
            if g.tiler != nil { g.tiler = gpu * 0.6 }
            r.gpu = g
        }
        if var m = r.memory {
            let total = Double(m.total)
            m.app = UInt64(total * app); m.compressed = UInt64(total * 0.12); m.wired = UInt64(total * 0.14)
            m.pressurePercent = min(0.45, app * 0.8)
            r.memory = m
        }
        if var n = r.network { n.downBytesPerSecond = down * 1e6; n.upBytesPerSecond = up * 1e6; r.network = n }
        if var d = r.disk { d.readBytesPerSecond = read * 1e6; d.writeBytesPerSecond = write * 1e6; r.disk = d }
        for k in r.sensors.indices { r.sensors[k].celsius = min(58, heat + Double(k % 5) - 2) }
        for k in r.fans.indices where r.fans[k].maxRPM > 0 { r.fans[k].rpm = r.fans[k].maxRPM * fan }
        readings.append(r)
    }

    var samples: [[String: Double]] = []
    var cards: [String: Any] = [:]
    for f in 0..<frames {
        let upTo = seconds - (frames - 1 - f) * gap
        let r = readings[upTo - 1]
        let live = Monitor.preview(Array(readings[0..<upTo]))
        render(PopoverView(kind: .overview, snapshot: r).environment(live).environment(example).coordinateSpace(.named("heron.popover")), "site-popover-\(f)")
        if f == 0 {
            for (part, rect) in panels.cardFrames {
                cards[part.rawValue] = [rect.minX, rect.minY, rect.width, rect.height].map { (Double($0) * 10).rounded() / 10 }
            }
        }
        for part in OverviewPart.allCases {
            render(PopoverView(kind: PopoverKind(part), snapshot: r).environment(live).environment(example), "site-panel-\(part.rawValue)-\(f)")
        }
        // The same readings for the page's menu bar item, so it agrees with the frame beside it.
        var sample: [String: Double] = [:]
        if let c = r.cpu { sample["cpu"] = (c.total * 100).rounded() }
        if let g = r.gpu { sample["gpu"] = (g.device * 100).rounded() }
        if let m = r.memory { sample["mem"] = (m.usedFraction * 100).rounded() }
        if let hot = r.hottest { sample["temp"] = hot.celsius.rounded() }
        if let n = r.network { sample["down"] = n.downBytesPerSecond / 1e6; sample["up"] = n.upBytesPerSecond / 1e6 }
        samples.append(sample)
    }
    cards["frames"] = frames
    cards["samples"] = samples
    if let json = try? JSONSerialization.data(withJSONObject: cards, options: [.sortedKeys]) {
        try? json.write(to: output.appendingPathComponent("site-cards.json"))
    }
    UserDefaults.standard.removePersistentDomain(forName: suite)
}

/// A small seeded generator (SplitMix64): the same frames on every run.
struct SeededRandom {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
    }
}
