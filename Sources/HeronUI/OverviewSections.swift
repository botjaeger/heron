import HeronCore
import SwiftUI

struct CPUSection: View {
    /// The readings drawn (the monitor's latest, or heron-snap's edge cases).
    var snapshot: Snapshot
    @Environment(Monitor.self) private var monitor
    @Environment(AppSettings.self) private var settings
    var body: some View {
        let cpu = snapshot.cpu
        let user = cpu?.user ?? 0, system = cpu?.system ?? 0, total = cpu?.total ?? 0
        let celsius = SensorSummary.value(.cpu, in: snapshot)
        // "79° · Idle 66%" under the chart.
        let idle = Text("Idle ") + Text(Format.percent(cpu?.idle ?? 1)).font(Theme.number(12, weight: .medium)).foregroundStyle(Color.primary)
        let trailing = celsius.map { temperatureText($0, settings) + Text(" · ") + idle } ?? idle
        VStack(spacing: 10) {
            // The lead: the total, its last 10 minutes, user and system under it.
            Card(spacing: 10) {
                PanelHero(
                    number: Format.percent(total), sub: "all cores", color: Theme.cpu,
                    item: HistoryItem(part: .cpu, metric: .cpu, title: "Total load", unit: .percent, color: Theme.cpu))
                UserSystemLegend(user: user, system: system, trailing: trailing)
            }
            if settings.showCores, let cores = cpu?.cores, !cores.isEmpty {
                Card(spacing: 10) {
                    PanelCaption(text: "Cores", trailing: "\(cores.count) total")
                    CoreRings(cores: cores, showsKinds: false)
                    // Each kind's legend keeps its whole text ("10 Performance 100%"); when both
                    // do not fit on one line the second wraps under the first, never cut short.
                    WrapLayout(spacing: 12, lineSpacing: 4) {
                        ForEach([CoreLoad.Kind.efficiency, .performance, .unknown], id: \.self) { kind in
                            if let load = cores.averageLoad(of: kind) {
                                let count = cores.filter { $0.kind == kind }.count
                                let legend = HStack(spacing: 5) {
                                    Circle().fill(CoreRings.color(kind)).frame(width: 8, height: 8)
                                    Text(kind == .unknown ? "\(count) cores" : "\(count) \(kind == .efficiency ? "Efficiency" : "Performance")").foregroundStyle(Theme.muted)
                                    Text(Format.percent(load)).font(Theme.number(12, weight: .semibold))
                                }.font(.system(size: 12)).fixedSize()
                                switch kind {
                                case .efficiency:
                                    HistoryRow(item: HistoryItem(part: .cpu, metric: .cpuEfficiency, title: "Efficiency cores", unit: .percent, color: Theme.cpu)) { legend }
                                case .performance:
                                    HistoryRow(item: HistoryItem(part: .cpu, metric: .cpuPerformance, title: "Performance cores", unit: .percent, color: Theme.cpu)) { legend }
                                case .unknown: legend
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            let details = PanelRows.cpuDetails(snapshot, unit: settings.temperatureUnit)
            if !details.isEmpty {
                Card(spacing: 0) { PanelRowList(rows: details) }
            }
            if settings.showCPUProcesses {
                ProcessList(
                    title: "Top processes", caption: "100% = one core",
                    rows: snapshot.topCPU.map { ProcessList.Row(name: $0.title, value: String(format: "%.1f%%", $0.cpu * 100), amount: $0.cpu, pid: $0.pid) },
                    color: Theme.cpu, waiting: snapshot.awaitingReadings)
            }
        }
    }
}

struct GPUSection: View {
    /// The readings drawn (the monitor's latest, or heron-snap's edge cases).
    var snapshot: Snapshot
    @Environment(Monitor.self) private var monitor
    @Environment(AppSettings.self) private var settings
    var body: some View {
        let gpu = snapshot.gpu
        let device = gpu?.device ?? 0
        VStack(spacing: 10) {
            Card(spacing: 10) {
                PanelHero(
                    number: Format.percent(device), sub: "device", color: Theme.gpu,
                    item: HistoryItem(part: .gpu, metric: .gpu, title: "GPU utilisation", unit: .percent, color: Theme.gpu))
                let notes = [
                    SensorSummary.value(.gpu, in: snapshot).map { temperatureText($0, settings) },
                    snapshot.power?.gpu.map { Text(Format.watts($0)) },
                ].compactMap { $0 }
                if let first = notes.first {
                    notes.dropFirst().reduce(first) { $0 + Text(" · ") + $1 }.font(.system(size: 12)).foregroundStyle(Theme.muted)
                }
            }
            let details = PanelRows.gpuDetails(snapshot, unit: settings.temperatureUnit)
            if !details.isEmpty {
                Card(spacing: 0) { PanelRowList(rows: details) }
            }
        }
    }
}

/// Memory pressure's zones on its bar, as shares of the bar: Normal, Warning, Critical. A picture
/// of the kernel's level, not a rule: the level itself comes from the kernel.
enum PressureZones {
    static let shares: [(title: String, share: Double, level: MemoryReading.Pressure)] = [("Normal", 0.5, .normal), ("Warning", 0.3, .warning), ("Critical", 0.2, .critical)]

    /// What the level means, in one line.
    static func meaning(_ p: MemoryReading.Pressure) -> String {
        switch p {
        case .critical: return "Memory is short; apps may slow down until some are quit."
        case .warning: return "macOS is compressing memory to keep apps responsive."
        default: return "There is room for what is running."
        }
    }
}

struct MemorySection: View {
    /// The readings drawn (the monitor's latest, or heron-snap's edge cases).
    var snapshot: Snapshot
    @Environment(Monitor.self) private var monitor
    @Environment(AppSettings.self) private var settings
    var body: some View {
        let m = snapshot.memory
        let total = Double(max(1, m?.total ?? 1))
        let used = m?.usedFraction ?? 0
        let ofTotal = "\(String(format: "%.1f", Double(m?.used ?? 0) / 1_073_741_824)) of \(Format.bytes(m?.total ?? 0))"
        VStack(spacing: 10) {
            // The lead: pressure when the kernel gives a percentage (else memory used), its last
            // 10 minutes, then the split bar over its rows, each with its swatch.
            Card(spacing: 8) {
                if let p = m?.pressurePercent {
                    PanelHero(number: Format.percent(p), sub: "pressure · \(ofTotal)", color: Theme.memory, item: PanelRows.pressureHistory)
                } else {
                    PanelHero(
                        number: Format.percent(used), sub: "used · \(ofTotal)", color: Theme.memory,
                        item: HistoryItem(part: .memory, metric: .memory, title: "Memory used", unit: .percent, color: Theme.memory))
                }
                if let m {
                    let bytes = [m.app, m.wired, m.compressed, m.cached]
                    SplitMeter(parts: zip(bytes, PanelRows.memoryColors).map { (Double($0) / total, $1) }, height: 10)
                }
                PanelRowList(rows: PanelRows.memoryParts(snapshot))
            }
            if let m {
                Card(spacing: 8) {
                    let header = HStack(spacing: 8) {
                        Text("Pressure").font(.system(size: 13, weight: .semibold))
                        Spacer(minLength: 8)
                        if let p = m.pressurePercent { BigNumber(number: wholePercent(p), unit: "%", size: 17) }
                        Text(m.pressure.rawValue.capitalized).font(.system(size: 13, weight: .semibold)).foregroundStyle(pressureColor(m.pressure))
                    }
                    // The kernel's percentage has a history; the level word alone has none.
                    if m.pressurePercent != nil { HistoryRow(item: PanelRows.pressureHistory) { header } } else { header }
                    if let p = m.pressurePercent { PressureBar(fraction: p, level: m.pressure) }
                    Text(PressureZones.meaning(m.pressure)).font(.system(size: 12)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    PanelRowView(row: PanelRows.swap(m))
                }
            }
            if settings.showMemoryProcesses {
                ProcessList(
                    title: "Top processes", caption: nil,
                    rows: snapshot.topMemory.map { ProcessList.Row(name: $0.title, value: Format.bytes($0.memory), amount: Double($0.memory), pid: $0.pid) },
                    color: Theme.memory, waiting: snapshot.awaitingReadings)
            }
        }
    }
}

/// Memory pressure as a bar over its three zones, filled to the kernel's percentage in the level's
/// colour, with a marker; the zone names under it, the current one in its colour.
struct PressureBar: View {
    var fraction: Double
    var level: MemoryReading.Pressure

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                let w = geo.size.width, x = w * CGFloat(fraction.unitClamped)
                ZStack(alignment: .leading) {
                    HStack(spacing: 2) {
                        ForEach(PressureZones.shares, id: \.title) { zone in
                            Rectangle().fill(pressureColor(zone.level).opacity(0.22)).frame(width: max(0, w * zone.share - 2))
                        }
                    }
                    .clipShape(Capsule())
                    Capsule().fill(pressureColor(level)).frame(width: x)
                    RoundedRectangle(cornerRadius: 1).fill(Color.primary).frame(width: 2, height: 14).offset(x: x - 1)
                }
            }
            .frame(height: 8)
            GeometryReader { geo in
                HStack(spacing: 0) {
                    ForEach(PressureZones.shares, id: \.title) { zone in
                        Text(zone.title).font(.system(size: 11, weight: zone.level == level ? .semibold : .regular))
                            .foregroundStyle(zone.level == level && level != .normal ? pressureColor(level) : Theme.muted)
                            .frame(width: geo.size.width * zone.share, alignment: .leading)
                    }
                }
            }
            .frame(height: 14)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Memory pressure \(Format.percent(fraction)), \(level.rawValue)")
    }
}

struct DiskSection: View {
    /// The readings drawn (the monitor's latest, or heron-snap's edge cases).
    var snapshot: Snapshot

    /// A volume's free space under its bar; nil for the startup volume, whose free space is the
    /// panel's hero: said once, not twice.
    static func volumeFree(_ v: VolumeReading, in s: Snapshot) -> String? {
        v.isRoot && s.rootVolume != nil ? nil : Format.diskBytes(v.available)
    }

    @Environment(Monitor.self) private var monitor
    @Environment(AppSettings.self) private var settings
    var body: some View {
        let d = snapshot.disk
        let ssd = SensorSummary.value(.ssd, in: snapshot)
        VStack(spacing: 10) {
            if let root = snapshot.rootVolume {
                let free = NumberParts.split(Format.diskBytes(root.available))
                // No history of free space: the number alone.
                Card(spacing: 8) { PanelHero(number: "\(free.number) \(free.unit)", sub: "free of \(Format.diskBytes(root.total))", color: .primary) }
            }
            ForEach(d?.volumes ?? []) { v in
                let color = Warnings.color(volume: v)
                Card(spacing: 8) {
                    HStack {
                        Text(v.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Spacer(minLength: 8)
                        let used = OverviewSection.usedOf(v.used, v.total)
                        BigNumber(number: used.number, unit: used.unit, size: 17)
                    }
                    Meter(fraction: v.usedFraction, color: color, height: 8)
                    HStack {
                        if let free = Self.volumeFree(v, in: snapshot) {
                            Text(free).font(Theme.number(12, weight: .semibold)).foregroundStyle(Color.primary) + Text(" free")
                        }
                        Spacer(minLength: 8)
                        Text("\(v.format) · \(v.isInternal ? "internal" : "external")")
                    }
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
                    if v.isRoot, let ssd {
                        PanelRowView(
                            row: PanelRows.temperature(
                                "SSD temperature", ssd, settings.temperatureUnit,
                                history: HistoryItem(part: .disk, metric: .sensorSSD, title: "SSD temperature", unit: .temperature, color: Theme.warning)))
                    }
                }
            }
            Card(spacing: 8) {
                HStack(spacing: 8) {
                    Text("Activity").font(.system(size: 13, weight: .semibold))
                    HistoryButton(item: HistoryItem(part: .disk, metric: .diskRead, title: "Disk read", unit: .rate, color: .primary))
                    Spacer()
                }
                // Read up in the text colour, write down in grey, one scale, named at the left.
                LabelledMirroredBars(
                    up: monitor.history[.diskRead].last(MirroredBars.slots), down: monitor.history[.diskWrite].last(MirroredBars.slots),
                    upColor: .primary, downColor: Theme.muted, upTitle: "Read", downTitle: "Write", format: { Format.rate($0) })
                AxisLabels(labels: ["\(MirroredBars.slots) s ago", "now"])
                if let d {
                    HStack(alignment: .top) {
                        RateFigure(
                            title: "Read", text: Format.rate(d.readBytesPerSecond), color: .primary, size: 22,
                            history: HistoryItem(part: .disk, metric: .diskRead, title: "Disk read", unit: .rate, color: .primary))
                        Spacer()
                        RateFigure(
                            title: "Write", text: Format.rate(d.writeBytesPerSecond), color: Theme.upload, size: 22, trailing: true,
                            history: HistoryItem(part: .disk, metric: .diskWrite, title: "Disk write", unit: .rate, color: Theme.upload))
                    }
                }
                PanelRowList(rows: PanelRows.diskTotals(snapshot))
            }
        }
    }
}

/// "Download / ↓ 31 KB/s": a rate's name over its big value, clickable for its history.
private struct RateFigure: View {
    var title: String
    var text: String
    var color: Color
    var icon: HeronIcon?
    var size: CGFloat = 24
    var trailing = false
    var history: HistoryItem?

    var body: some View {
        let parts = NumberParts.split(text)
        let figure = VStack(alignment: trailing ? .trailing : .leading, spacing: 4) {
            Text(title).font(.system(size: 11)).foregroundStyle(Theme.muted)
            HStack(spacing: 4) {
                if let icon { HeronIconView(icon, size: 16, weight: 2.2).foregroundStyle(color) }
                BigNumber(number: parts.number, unit: parts.unit, size: size, unitSize: size * 13 / 24, color: color, unitColor: color)
            }
        }
        if let history {
            HistoryLink(item: history) { figure }
        } else {
            figure
        }
    }
}

struct NetworkSection: View {
    /// The readings drawn (the monitor's latest, or heron-snap's edge cases).
    var snapshot: Snapshot
    @Environment(Monitor.self) private var monitor
    @Environment(AppSettings.self) private var settings
    @Environment(AppServices.self) private var services
    var body: some View {
        let n = snapshot.network
        let bits = settings.networkInBits
        VStack(spacing: 10) {
            Card(spacing: 10) {
                PanelHero(
                    number: Format.rate(n?.downBytesPerSecond ?? 0, bits: bits), sub: "download", color: Theme.network,
                    item: HistoryItem(part: .network, metric: .networkDown, title: "Download", unit: .networkRate, color: Theme.network))
            }
            Card(spacing: 0) {
                PanelRowList(rows: PanelRows.networkAddress(snapshot))
                if settings.showPublicIP {
                    DashedRule()
                    HStack(spacing: 8) {
                        Text("Public IP").foregroundStyle(Theme.muted)
                        Text("asks a web service").font(.system(size: 11)).foregroundStyle(Theme.muted)
                        Spacer()
                        if let ip = services.publicIP {
                            Text(ip).font(Theme.number(13, weight: .semibold))
                        } else {
                            Button("Look up") { services.fetchPublicIP() }.buttonStyle(.link).font(.system(size: 13, weight: .semibold))
                        }
                        Color.clear.frame(width: ChartGlyph.column, height: 1)
                    }
                    .font(.system(size: 13))
                    .frame(minHeight: 28)
                }
                DashedRule()
                PanelRowList(rows: PanelRows.networkSession(snapshot, bits: bits))
            }
        }
    }
}

struct SensorsSection: View {
    /// The readings drawn (the monitor's latest, or heron-snap's edge cases).
    var snapshot: Snapshot
    @Environment(Monitor.self) private var monitor
    @Environment(AppSettings.self) private var settings
    @Environment(AppServices.self) private var services
    @State private var showAll = false

    var body: some View {
        let s = snapshot
        let visible = s.sensors.filter { $0.isKnown || !settings.hideUnknownSensors }
        VStack(spacing: 10) {
            Card(spacing: 8) {
                // The lead: the hottest sensor, its last 10 minutes, then the fans turning at
                // their speed.
                if let hottest = s.hottest, visible.contains(where: { $0.id == hottest.id }) {
                    PanelHero(
                        number: Format.temperature(hottest.celsius, unit: settings.temperatureUnit), sub: "hottest · \(SensorSummary.hottestLabel(hottest))",
                        color: Warnings.color(celsius: hottest.celsius),
                        item: HistoryItem(part: .sensors, metric: .temperature, title: "Hottest sensor", unit: .temperature, color: Theme.warning))
                }
                if !s.fans.isEmpty {
                    WrapLayout(spacing: 18, lineSpacing: 6) {
                        ForEach(s.fans) { fan in
                            HStack(spacing: 8) {
                                SpinningFan(rpm: fan.rpm, size: 22).foregroundStyle(Theme.fan)
                                // A name wider than the panel is shortened (WrapLayout caps an item at the
                                // row's width); the speed stays whole.
                                HStack(spacing: 4) {
                                    Text(fan.name).lineLimit(1).truncationMode(.middle)
                                    Text(Format.rpm(fan.rpm)).fixedSize()
                                }
                                .font(.system(size: 12)).foregroundStyle(Theme.muted)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                PanelCaption(text: "Temperatures", trailing: visible.isEmpty ? nil : "hottest first")
                if visible.isEmpty {
                    Text("This Mac does not report any temperature sensors to Heron.").font(.system(size: 12)).foregroundStyle(Theme.muted)
                }
                VStack(spacing: 0) {
                    ForEach(Array(SensorSummary.hottestFirst(SensorSummary.groups(visible)).enumerated()), id: \.element.group) { index, item in
                        if index > 0 { DashedRule() }
                        HistoryRow(
                            item: HistoryItem(
                                part: .sensors, metric: .sensor(item.group), title: "\(item.group.rawValue) temperature",
                                unit: .temperature, color: Theme.warning)
                        ) {
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.group.rawValue).foregroundStyle(Theme.muted).lineLimit(1)
                                    Meter(fraction: item.celsius / Warnings.barScaleCelsius, color: Theme.warning.opacity(0.7), height: 3)
                                }
                                .frame(width: 150)
                                Spacer(minLength: 8)
                                Text(Format.temperature(item.celsius, unit: settings.temperatureUnit)).font(Theme.number(13, weight: .semibold))
                                    .foregroundStyle(Warnings.color(celsius: item.celsius))
                            }
                            .font(.system(size: 13))
                            .frame(minHeight: 32)
                        }
                    }
                }
                if !visible.isEmpty {
                    DisclosureGroup(isExpanded: $showAll) {
                        ScrollView {
                            VStack(spacing: 4) {
                                ForEach(visible) { sensor in
                                    KeyValueRow(key: sensor.name, value: Format.temperature(sensor.celsius, unit: settings.temperatureUnit))
                                }
                            }
                        }.frame(maxHeight: 180)
                    } label: {
                        Text("All \(visible.count) sensors").font(.system(size: 13, weight: .medium))
                    }
                }
            }
            Card(spacing: 6) {
                let top = s.fans.map(\.maxRPM).max() ?? 0
                PanelCaption(text: "Fans", trailing: top > 0 ? "max \(Format.rpm(top))" : nil)
                if s.fans.isEmpty {
                    Text("This Mac has no fans.").font(.system(size: 12)).foregroundStyle(Theme.muted)
                }
                ForEach(PanelRows.fans(s)) { row in
                    if let item = row.history {
                        HistoryRow(item: item) {
                            VStack(spacing: 5) {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(row.key).foregroundStyle(Theme.muted).lineLimit(1)
                                    Spacer(minLength: 8)
                                    let rpm = NumberParts.split(row.value)
                                    Text(rpm.number).font(Theme.number(13, weight: .semibold)) + Text(" " + rpm.unit).font(.system(size: 11)).foregroundStyle(Theme.muted)
                                    if let share = row.share {
                                        Text(Format.percent(share)).font(.system(size: 11)).foregroundStyle(Theme.muted).monospacedDigit()
                                            .frame(width: 34, alignment: .trailing)
                                    }
                                }
                                .font(.system(size: 13))
                                if let share = row.share { Meter(fraction: share, color: Theme.fan, height: 4) }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
                if !s.fans.isEmpty {
                    Text("macOS controls the fans; Heron only reads them.").font(.system(size: 11)).foregroundStyle(Theme.muted)
                }
            }
            let power = PanelRows.power(s)
            if !power.isEmpty {
                Card(spacing: 4) {
                    PanelCaption(text: "Power")
                    PanelRowList(rows: power)
                }
            }
        }
    }
}

struct BatterySection: View {
    /// The readings drawn (the monitor's latest, or heron-snap's charge-limit case).
    var snapshot: Snapshot
    @Environment(Monitor.self) private var monitor
    @Environment(AppSettings.self) private var settings
    var body: some View {
        let b = snapshot.battery
        VStack(spacing: 10) {
            if let b, b.present {
                Card(spacing: 10) {
                    PanelHero(
                        number: Format.percent(b.percent), sub: b.isCharging ? "charging" : (b.onAC ? "on power adapter" : "on battery"),
                        color: Warnings.isLow(b) ? Theme.warning : Theme.memory,
                        item: HistoryItem(part: .battery, metric: .battery, title: "Battery charge", unit: .percent, color: Theme.memory))
                    ChargeMeter(battery: b, height: 10, labelled: true)
                        .padding(.top, b.chargeLimit == nil ? 0 : 14)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(BatteryStatus.text(b)).font(.system(size: 13, weight: .semibold))
                        if let limit = b.chargeLimit {
                            Text("macOS stops charging at \(wholePercent(limit))% to protect the battery.")
                                .font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                Card(spacing: 0) { PanelRowList(rows: PanelRows.battery(snapshot, unit: settings.temperatureUnit)) }
                if settings.showCPUProcesses {
                    ProcessList(
                        title: "Using the most CPU", caption: "100% = one core",
                        rows: snapshot.topCPU.prefix(3).map { ProcessList.Row(name: $0.title, value: String(format: "%.0f%%", $0.cpu * 100), amount: $0.cpu, pid: $0.pid) },
                        color: Theme.memory, waiting: snapshot.awaitingReadings, reserved: 3)
                }
            } else {
                Card { Text("This Mac has no battery.").font(.system(size: 12)).foregroundStyle(Theme.muted) }
            }
        }
    }
}
