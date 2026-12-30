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
        VStack(spacing: 9) {
            // The lead: the total, its last 10 minutes, user, system and idle under it.
            Card(spacing: 8) {
                PanelHero(
                    number: Format.percent(total), sub: "all cores", color: Theme.cpu,
                    item: HistoryItem(part: .cpu, metric: .cpu, title: "Total load", unit: .percent, color: Theme.cpu))
                SwatchLegend(items: SwatchLegend.load(user: user, system: system) + [.init(name: "Idle", value: Format.percent(cpu?.idle ?? 1), color: Theme.track)])
            }
            if settings.showCores, let cores = cpu?.cores, !cores.isEmpty {
                Card(spacing: 8) {
                    PanelCaption(text: "Cores")
                    CoreRings(cores: cores)
                    VStack(spacing: 0) {
                        DashedRule(); PanelRowList(rows: PanelRows.cores(cores))
                    }
                }
            }
            let details = PanelRows.cpuDetails(snapshot, unit: settings.temperatureUnit)
            if !details.isEmpty {
                PanelCard { PanelRowList(rows: details) }
            }
            if settings.showCPUProcesses {
                ProcessList(
                    title: "Top processes", caption: "100% = one core",
                    rows: snapshot.topCPU.map { ProcessList.Row(name: $0.title, value: ProcessList.percent($0.cpu), amount: $0.cpu, pid: $0.pid) },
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
        VStack(spacing: 9) {
            Card(spacing: 8) {
                PanelHero(
                    number: Format.percent(snapshot.gpu?.device ?? 0), sub: "usage", color: Theme.gpu,
                    item: HistoryItem(part: .gpu, metric: .gpu, title: "GPU usage", unit: .percent, color: Theme.gpu))
            }
            let details = PanelRows.gpuDetails(snapshot, unit: settings.temperatureUnit)
            if !details.isEmpty {
                PanelCard { PanelRowList(rows: details) }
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
        case .critical: return "Memory is short; apps may slow down"
        case .warning: return "macOS is compressing memory"
        default: return "There is room for what is running"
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
        VStack(spacing: 9) {
            // The lead: what is used, its last 10 minutes, on the scale of the memory there is.
            Card(spacing: 8) {
                PanelHero(
                    number: Format.bytes(m?.used ?? 0), sub: "used of \(MemorySummary.installed(m?.total ?? 0))", color: Theme.memory,
                    item: HistoryItem(part: .memory, metric: .memory, title: "Memory used", unit: .percent, color: Theme.memory), unit: .bytes, factor: total, top: total)
            }
            if let m {
                Card(spacing: 8) {
                    PanelCaption(text: "What fills it")
                    let bytes = [m.app, m.wired, m.compressed, m.cached]
                    SplitMeter(parts: zip(bytes, PanelRows.memoryColors).map { (Double($0) / total, $1) }, height: 10)
                    VStack(spacing: 0) {
                        DashedRule(); PanelRowList(rows: PanelRows.memoryParts(snapshot))
                    }
                }
                Card(spacing: 8) {
                    PanelCaption(text: "Pressure", trailing: PressureZones.meaning(m.pressure))
                    PressureBar(fraction: m.pressurePercent, level: m.pressure)
                    VStack(spacing: 0) {
                        DashedRule(); PanelRowList(rows: [PanelRows.pressure(m), PanelRows.swap(m)])
                    }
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
/// colour (without one, to the end of the level's zone); the zone names under it, the current one
/// in its colour.
struct PressureBar: View {
    var fraction: Double?
    var level: MemoryReading.Pressure

    /// Where a level's zone ends on the bar.
    static func end(_ level: MemoryReading.Pressure) -> Double {
        let i = PressureZones.shares.firstIndex { $0.level == level } ?? 0
        return PressureZones.shares[...i].reduce(0) { $0 + $1.share }
    }

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    HStack(spacing: 2) {
                        ForEach(PressureZones.shares, id: \.title) { zone in
                            Rectangle().fill(pressureColor(zone.level).opacity(0.22)).frame(width: max(0, w * zone.share - 2))
                        }
                    }
                    Rectangle().fill(pressureColor(level)).frame(width: w * CGFloat((fraction ?? Self.end(level)).unitClamped))
                }
                .clipShape(RoundedRectangle(cornerRadius: Paper.barRadius))
            }
            .frame(height: 10)
            GeometryReader { geo in
                HStack(spacing: 0) {
                    ForEach(PressureZones.shares, id: \.title) { zone in
                        Text(zone.title).font(.system(size: 11, weight: zone.level == level ? .semibold : .regular))
                            .foregroundStyle(zone.level != level ? Theme.muted : level == .normal ? Color.primary : pressureColor(level))
                            .frame(width: geo.size.width * zone.share, alignment: .leading)
                    }
                }
            }
            .frame(height: 14)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Memory pressure \(fraction.map { Format.percent($0) + ", " } ?? "")\(level.rawValue)")
    }
}

/// A panel card of rows alone: the rows bring their own height, so the card adds little above and below.
struct PanelCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View { Card(spacing: 0) { VStack(spacing: 0) { content }.padding(.vertical, -4) } }
}

struct DiskSection: View {
    /// The readings drawn (the monitor's latest, or heron-snap's edge cases).
    var snapshot: Snapshot

    /// The volumes listed under the lead: every one but the startup volume, whose free space the
    /// lead says: said once, not twice.
    static func others(_ s: Snapshot) -> [VolumeReading] {
        (s.disk?.volumes ?? []).filter { !$0.isRoot || s.rootVolume == nil }
    }

    @Environment(AppSettings.self) private var settings
    var body: some View {
        let s = snapshot
        VStack(spacing: 9) {
            if let root = s.rootVolume {
                // No history of free space: the number and the bar of what is used.
                Card(spacing: 8) {
                    PanelHero(
                        number: Format.diskBytes(root.available), sub: "free of \(Format.diskBytes(root.total))",
                        color: Warnings.isNearlyFull(root) ? Theme.warning : OverviewPart.disk.titleColor)
                    Meter(fraction: root.usedFraction, color: Warnings.isNearlyFull(root) ? Theme.warning : OverviewPart.disk.color)
                }
            }
            let others = Self.others(s)
            if !others.isEmpty {
                Card(spacing: 4) {
                    PanelCaption(text: s.rootVolume == nil ? "Volumes" : "Other volumes")
                    PanelRowList(
                        rows: others.map {
                            PanelRow(
                                id: $0.id, key: $0.name, value: "\(Format.diskBytes($0.available)) free", hint: "of \(Format.diskBytes($0.total))",
                                share: $0.usedFraction, barColor: Warnings.isNearlyFull($0) ? Theme.warning : OverviewPart.disk.color)
                        })
                }
            }
            if let d = s.disk {
                Card(spacing: 8) {
                    PanelCaption(text: "Activity")
                    ActivityChart(
                        title: "Read", value: Format.rate(d.readBytesPerSecond),
                        item: HistoryItem(part: .disk, metric: .diskRead, title: "Read", unit: .rate, color: OverviewPart.disk.color))
                    ActivityChart(
                        title: "Write", value: Format.rate(d.writeBytesPerSecond),
                        item: HistoryItem(part: .disk, metric: .diskWrite, title: "Write", unit: .rate, color: OverviewPart.disk.color))
                }
            }
            let totals = PanelRows.diskTotals(s)
            if !totals.isEmpty {
                Card(spacing: 4) {
                    PanelCaption(text: "Since the Mac started")
                    PanelRowList(rows: totals)
                }
            }
            if let ssd = SensorSummary.value(.ssd, in: s) {
                PanelCard {
                    PanelRowView(
                        row: PanelRows.temperature(
                            "SSD Temperature", ssd, settings.temperatureUnit,
                            history: HistoryItem(part: .disk, metric: .sensorSSD, title: "SSD temperature", unit: .temperature, color: Theme.warning)))
                }
            }
        }
    }
}

/// "Read ...... 19 MB/s" over its last 10 minutes: one direction of the disk. Its title opens its
/// history.
private struct ActivityChart: View {
    var title: String
    var value: String
    var item: HistoryItem
    @Environment(Monitor.self) private var monitor
    @State private var hover: Double?

    var body: some View {
        let range = PanelHero.range
        let values = monitor.history.series(item.source, seconds: range.rawValue, points: 120)
        VStack(alignment: .leading, spacing: 8) {
            HistoryLink(item: item) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 8)
                    Text(value).font(Theme.number(15, weight: .semibold))
                }
            }
            if values.count > 1 {
                TimePlot(
                    lines: [.init(name: title, values: values, color: item.color, fill: true)], top: HistoryView.top(values, item.unit), unit: item.unit,
                    coverage: TimeAxis.coverage(recorded: monitor.history.seconds(item.source), range: range.rawValue), range: range, room: 60, middle: false, hover: $hover
                )
                .frame(height: 49)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(title), last 10 minutes")
                .accessibilityValue(value)
            }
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
        VStack(spacing: 9) {
            Card(spacing: 8) {
                PanelHero(
                    number: Format.rate(n?.downBytesPerSecond ?? 0, bits: bits), sub: "download", color: Theme.network, item: PanelRows.download, second: PanelRows.upload)
                HStack(spacing: 12) {
                    HistoryLink(item: PanelRows.download) { SwatchLegend(items: [.init(name: "Download", color: Theme.network)]).fixedSize() }
                    HistoryLink(item: PanelRows.upload) {
                        SwatchLegend(items: [.init(name: "Upload", value: Format.rate(n?.upBytesPerSecond ?? 0, bits: bits), color: Theme.upload)]).fixedSize()
                    }
                }
            }
            PanelCard {
                // The interface is under the panel's title.
                let address = PanelRows.networkAddress(snapshot).filter { $0.key != "Interface" }
                PanelRowList(rows: address)
                if settings.showPublicIP {
                    if !address.isEmpty { DashedRule() }
                    HStack(spacing: 8) {
                        Text("Public IP").foregroundStyle(Theme.muted)
                        Text("Asks a web service").font(.system(size: 11)).foregroundStyle(Theme.muted)
                        Spacer()
                        if let ip = services.publicIP {
                            Text(ip).font(Theme.number(13, weight: .semibold))
                        } else {
                            Button("Look Up") { services.fetchPublicIP() }.buttonStyle(.plain).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.navyText)
                        }
                        Color.clear.frame(width: ChartGlyph.column, height: 1)
                    }
                    .font(.system(size: 13))
                    .frame(minHeight: 28)
                }
                if settings.showPublicIP || !address.isEmpty { DashedRule() }
                PanelRowList(rows: PanelRows.networkSession(snapshot))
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
        VStack(spacing: 9) {
            // The lead: the hottest sensor and its last 10 minutes.
            if let hottest = s.hottest, visible.contains(where: { $0.id == hottest.id }) {
                Card(spacing: 8) {
                    PanelHero(
                        number: Format.temperature(hottest.celsius, unit: settings.temperatureUnit), sub: "hottest · \(SensorSummary.hottestLabel(hottest))",
                        color: Warnings.isHot(hottest.celsius) ? Theme.warning : Theme.fan,
                        item: HistoryItem(part: .sensors, metric: .temperature, title: "Hottest sensor", unit: .temperature, color: Theme.fan))
                }
            }
            Card(spacing: 4) {
                PanelCaption(text: "Temperatures", trailing: visible.isEmpty ? nil : "Hottest first")
                if visible.isEmpty {
                    Text("This Mac does not report any temperature sensors to Heron.").font(.system(size: 12)).foregroundStyle(Theme.muted)
                } else {
                    PanelRowList(rows: PanelRows.temperatures(visible, unit: settings.temperatureUnit))
                    DashedRule()
                    DisclosureGroup(isExpanded: $showAll) {
                        ScrollView {
                            VStack(spacing: 4) {
                                ForEach(visible) { sensor in
                                    KeyValueRow(key: sensor.name, value: Format.temperature(sensor.celsius, unit: settings.temperatureUnit))
                                }
                            }
                        }.frame(maxHeight: 180)
                    } label: {
                        Text("All \(visible.count) Sensors").font(.system(size: 13))
                    }
                    .padding(.top, 4)
                }
            }
            if !s.fans.isEmpty {
                Card(spacing: 4) {
                    let top = s.fans.map(\.maxRPM).max() ?? 0
                    PanelCaption(text: "Fans", trailing: top > 0 ? "Highest speed \(Format.rpm(top))" : nil)
                    PanelRowList(rows: PanelRows.fans(s))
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
        VStack(spacing: 9) {
            if let b, b.present {
                Card(spacing: 10) {
                    let status = BatteryStatus.sentence(b)
                    PanelHero(
                        number: Format.percent(b.percent), sub: status.prefix(1).lowercased() + status.dropFirst(),
                        color: Warnings.isLow(b) ? Theme.warning : Theme.battery,
                        item: HistoryItem(part: .battery, metric: .battery, title: "Battery charge", unit: .percent, color: Theme.battery))
                    ChargeMeter(battery: b, height: 12)
                    if let limit = b.chargeLimit {
                        Text("macOS stops charging at \(wholePercent(limit))% to protect the battery.")
                            .font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
                PanelCard { PanelRowList(rows: PanelRows.battery(snapshot, unit: settings.temperatureUnit)) }
            } else {
                Card { Text("This Mac has no battery.").font(.system(size: 12)).foregroundStyle(Theme.muted) }
            }
        }
    }
}
