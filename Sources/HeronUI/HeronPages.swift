import HeronCore
import SwiftUI

// The Heron window's pages (Main mockup): Overview, and one generic page per hardware section
// ("Hardware pages" boards) with two sides, as AI usage has: Usage (one chart, the readings that
// drive it, then lists) and Settings (`PageOptions`). Built from the panels' own helpers
// (`PanelRows`, `SensorSummary`, `FanSummary`, `Warnings`), so a reading reads the same in the menu
// bar, the popover, its panel and here.

/// The page's heading: a small-caps label over the title in the display face, controls at the right.
struct PageHeading<Trailing: View>: View {
    var label: String
    var title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(11 * Paper.labelTracking).foregroundStyle(Theme.muted)
                    .lineLimit(1)
                Text(title).font(Theme.display(34)).lineLimit(1).minimumScaleFactor(0.6)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 8)
            trailing
        }
    }
}

// MARK: - What a hardware page shows

/// What the page's chart draws: one of the readings under it, a core, or a row of a list below.
enum PageSelection: Hashable {
    case reading(String)
    case core(Int)
    case row(HistoryItem)
}

/// One hardware page's Usage side, a pure function of the readings and settings (tests check it):
/// the line over the title, the readings that drive the chart, and the lists under it. A reading
/// this Mac does not give is left out, never drawn as a placeholder.
struct DetailPageModel {
    /// A reading in the strip under the chart; picked, the chart draws its history.
    struct Reading: Identifiable {
        var key: String
        var value: String
        /// Its warning colour, or a state's (memory pressure); nil: the ink, the page's colour when picked.
        var alert: Color?
        var note: String?
        /// One history, or several drawn as their average (the fans).
        var sources: [HistorySource]
        var unit: HistoryItem.Unit
        /// The chart's full height; nil fits the values.
        var top: Double?
        /// The history's numbers times this are the reading's unit (memory used is kept as a share).
        var factor = 1.0
        /// The reading drawn faintly with it on the same scale (upload with download).
        var beside: String?
        var id: String { key }
    }

    /// A row of a list below: `PanelRow` with what the page adds to it.
    struct Row: Identifiable {
        enum Action: Hashable { case publicIP, batterySettings }
        var row: PanelRow
        /// Its bar, 0...1; nil draws none.
        var fraction: Double?
        var action: Action?
        /// A process, for its icon.
        var process: ProcessList.Row?
        /// A fan, for its turning glyph.
        var fan: Fan?
        var id: String { row.key }
    }

    /// A sheet under the chart.
    struct Block: Identifiable {
        enum Content {
            /// Every core as a bar, in its kind's group.
            case cores
            /// Rows over a bar each.
            case bars
            /// One stacked bar over its rows (`Row.fraction`: its share, `PanelRow.dot`: its colour).
            case split
            /// Rows alone.
            case rows
        }
        var title: String
        var caption: String?
        var content: Content
        var rows: [Row] = []
        /// How much of the width it takes beside the others.
        var weight: CGFloat = 1
        var id: String { title }
    }

    var part: OverviewPart
    /// The line over the title: what this Mac has.
    var about: String
    var readings: [Reading]
    var blocks: [Block]

    /// The chart's colour; battery and sensors have none of their own in the text colour.
    var color: Color { Self.color(part) }
    static func color(_ part: OverviewPart) -> Color { part == .battery ? Theme.memory : part == .sensors ? Theme.fan : part.color }

    /// "E1 … E4, P1 … P6": each core's name by its kind and place among its kind ("Core 3" when the
    /// kind is unknown).
    static func coreNames(_ cores: [CoreLoad]) -> [String] {
        var seen: [CoreLoad.Kind: Int] = [:]
        return cores.map { core in
            seen[core.kind, default: 0] += 1
            let n = seen[core.kind]!
            switch core.kind {
            case .efficiency: return "E\(n)"
            case .performance: return "P\(n)"
            case .unknown: return "Core \(n)"
            }
        }
    }

    /// The cores of each kind this chip has, efficiency first, with their places in `cores`.
    static func coreGroups(_ cores: [CoreLoad]) -> [(kind: CoreLoad.Kind, title: String, places: [Int])] {
        [(CoreLoad.Kind.efficiency, "Efficiency"), (.performance, "Performance"), (.unknown, "All cores")].compactMap { kind, title in
            let places = cores.indices.filter { cores[$0].kind == kind }
            return places.isEmpty ? nil : (kind, title, places)
        }
    }

    @MainActor static func make(_ part: OverviewPart, _ s: Snapshot, _ settings: AppSettings) -> DetailPageModel? {
        switch part {
        case .cpu: return cpu(s, settings)
        case .gpu: return gpu(s, settings)
        case .memory: return memory(s, settings)
        case .disk: return disk(s, settings)
        case .network: return network(s, settings)
        case .battery: return battery(s, settings)
        case .sensors: return sensors(s, settings)
        case .ai: return nil
        }
    }

    // MARK: The parts

    /// A temperature reading on the scale every temperature bar uses, red when too hot.
    @MainActor private static func temperature(_ key: String, _ celsius: Double, _ source: Metric, note: String? = nil, _ settings: AppSettings) -> Reading {
        Reading(
            key: key, value: Format.temperature(celsius, unit: settings.temperatureUnit), alert: Warnings.isHot(celsius) ? Theme.warning : nil, note: note,
            sources: [.metric(source)], unit: .temperature, top: Warnings.barScaleCelsius)
    }

    private static func share(_ key: String, _ value: Double, _ source: Metric, note: String? = nil, beside: String? = nil, alert: Color? = nil) -> Reading {
        Reading(key: key, value: Format.percent(value), alert: alert, note: note, sources: [.metric(source)], unit: .percent, top: 1, beside: beside)
    }

    @MainActor private static func cpu(_ s: Snapshot, _ settings: AppSettings) -> DetailPageModel? {
        guard let cpu = s.cpu else { return nil }
        var readings = [share("All cores", cpu.total, .cpu, note: "User \(Format.percent(cpu.user)) · System \(Format.percent(cpu.system))")]
        let eff = cpu.cores.averageLoad(of: .efficiency), perf = cpu.cores.averageLoad(of: .performance)
        func clock(_ mhz: Double?, _ kind: CoreLoad.Kind) -> String {
            let n = cpu.cores.filter { $0.kind == kind }.count
            return "\(n) cores" + (mhz.map { " · \(Format.gigahertz($0))" } ?? "")
        }
        if let perf { readings.append(share("Performance", perf, .cpuPerformance, note: clock(s.clocks?.performanceMHz, .performance), beside: eff == nil ? nil : "Efficiency")) }
        if let eff { readings.append(share("Efficiency", eff, .cpuEfficiency, note: clock(s.clocks?.efficiencyMHz, .efficiency), beside: perf == nil ? nil : "Performance")) }
        if let c = SensorSummary.value(.cpu, in: s) { readings.append(temperature("Temperature", c, .cpuTemperature, note: "Its sensors’ average", settings)) }
        if let w = s.power?.cpu { readings.append(Reading(key: "Power", value: Format.watts(w), sources: [.metric(.cpuPower)], unit: .watts)) }
        if let load = cpu.loadAverage.first {
            let later = cpu.loadAverage.dropFirst().map { String(format: "%.2f", $0) }.joined(separator: " · ")
            readings.append(
                Reading(
                    key: "Load", value: String(format: "%.2f", load), note: later.isEmpty ? nil : "Then \(later)", sources: [.metric(.loadAverage)], unit: .number,
                    top: cpu.cores.isEmpty ? nil : max(Double(cpu.cores.count), load)))
        }
        var blocks: [Block] = []
        if settings.showCores, !cpu.cores.isEmpty { blocks.append(Block(title: "Cores", caption: "Click a core for its history", content: .cores, weight: 1.5)) }
        if settings.showCPUProcesses {
            blocks += processes(
                "Top processes", caption: "100% = one core",
                s.topCPU.map { ProcessList.Row(name: $0.title, value: String(format: "%.1f%%", $0.cpu * 100), amount: $0.cpu, pid: $0.pid) })
        }
        return DetailPageModel(
            part: .cpu, about: "\(SystemInfo.shortChip(SystemInfo.chipName)) · \(cpu.cores.isEmpty ? SystemInfo.logicalCores : cpu.cores.count) cores", readings: readings,
            blocks: blocks)
    }

    @MainActor private static func gpu(_ s: Snapshot, _ settings: AppSettings) -> DetailPageModel? {
        guard let gpu = s.gpu else { return nil }
        // Usage leads: the number the menu bar, the card and the panel show.
        var readings = [share("Usage", gpu.device, .gpu)]
        if let r = gpu.renderer { readings.append(share("Renderer", r, .gpuRenderer, beside: gpu.tiler == nil ? nil : "Tiler")) }
        if let t = gpu.tiler { readings.append(share("Tiler", t, .gpuTiler, beside: gpu.renderer == nil ? nil : "Renderer")) }
        if let c = SensorSummary.value(.gpu, in: s) { readings.append(temperature("Temperature", c, .sensorGPU, note: "Its sensors’ average", settings)) }
        if let w = s.power?.gpu { readings.append(Reading(key: "Power", value: Format.watts(w), sources: [.metric(.gpuPower)], unit: .watts)) }
        return DetailPageModel(part: .gpu, about: SystemInfo.shortChip(SystemInfo.chipName), readings: readings, blocks: [])
    }

    @MainActor private static func memory(_ s: Snapshot, _ settings: AppSettings) -> DetailPageModel? {
        guard let m = s.memory else { return nil }
        let total = Double(m.total)
        var readings: [Reading] = []
        if let p = m.pressurePercent {
            readings.append(share("Pressure", p, .memoryPressure, note: m.pressure.rawValue.capitalized, alert: m.pressure == .normal ? nil : pressureColor(m.pressure)))
        }
        readings += [
            Reading(
                key: "Used", value: Format.bytes(m.used), note: "of \(Format.bytes(m.total)) installed", sources: [.metric(.memory)], unit: .bytes, top: total, factor: total),
            Reading(
                key: "Cached", value: Format.bytes(m.cached), note: "Given back when needed", sources: [.metric(.memoryCached)], unit: .bytes, top: total),
            Reading(key: "Swap", value: Format.bytes(m.swapUsed), note: "Memory kept on the disk", sources: [.metric(.swapUsed)], unit: .bytes),
        ]
        let parts = [m.app, m.wired, m.compressed, m.cached, m.free]
        var blocks = [
            Block(
                title: "What fills it", caption: Format.bytes(m.total), content: .split,
                rows: zip(PanelRows.memoryParts(s), parts).map { Row(row: $0, fraction: total > 0 ? Double($1) / total : 0) })
        ]
        if settings.showMemoryProcesses {
            blocks += processes(
                "Largest apps", caption: nil, s.topMemory.map { ProcessList.Row(name: $0.title, value: Format.bytes($0.memory), amount: Double($0.memory), pid: $0.pid) })
        }
        return DetailPageModel(part: .memory, about: "\(Format.bytes(m.total)) unified memory", readings: readings, blocks: blocks)
    }

    @MainActor private static func disk(_ s: Snapshot, _ settings: AppSettings) -> DetailPageModel? {
        guard let d = s.disk else { return nil }
        var readings = [
            Reading(key: "Read", value: Format.rate(d.readBytesPerSecond), sources: [.metric(.diskRead)], unit: .rate, beside: "Write"),
            Reading(key: "Write", value: Format.rate(d.writeBytesPerSecond), sources: [.metric(.diskWrite)], unit: .rate, beside: "Read"),
        ]
        if let c = SensorSummary.value(.ssd, in: s) { readings.append(temperature("SSD temperature", c, .sensorSSD, settings)) }
        var blocks: [Block] = []
        // Free space is said once, over the title: the volumes say how much each one uses.
        let volumes = d.volumes.map { v in
            let used = OverviewSection.usedOf(v.used, v.total)
            return Row(
                row: PanelRow(
                    key: v.name, value: "\(used.number) \(used.unit) used", valueColor: Warnings.color(volume: v), hint: "\(v.format) · \(v.isInternal ? "internal" : "external")"),
                fraction: v.usedFraction)
        }
        if !volumes.isEmpty { blocks.append(Block(title: "Volumes", caption: volumes.count > 1 ? "\(volumes.count) volumes" : nil, content: .bars, rows: volumes, weight: 1.5)) }
        let totals = [("Read", d.bytesReadSinceBoot), ("Written", d.bytesWrittenSinceBoot)].compactMap { key, bytes in
            bytes.map { Row(row: PanelRow(key: key, value: Format.bytes($0))) }
        }
        if !totals.isEmpty {
            blocks.append(Block(title: "Since the Mac started", caption: SystemInfo.bootDate.map { Format.uptime(since: $0, now: s.date) }, content: .rows, rows: totals))
        }
        return DetailPageModel(
            part: .disk, about: s.rootVolume.map { "\(Format.diskBytes($0.available)) free of \(Format.diskBytes($0.total))" } ?? "Hardware", readings: readings, blocks: blocks)
    }

    @MainActor private static func network(_ s: Snapshot, _ settings: AppSettings) -> DetailPageModel? {
        guard let n = s.network else { return nil }
        let bits = settings.networkInBits
        var connection = PanelRows.networkAddress(s).map { Row(row: $0) }
        if settings.showPublicIP { connection.append(Row(row: PanelRow(key: "Public IP", value: "", hint: "asks a web service"), action: .publicIP)) }
        return DetailPageModel(
            part: .network, about: [n.interfaceKind, n.interface].compactMap { $0 }.joined(separator: " · "),
            readings: [
                Reading(
                    key: "Download", value: Format.rate(n.downBytesPerSecond, bits: bits), sources: [.metric(.networkDown)], unit: .networkRate, beside: "Upload"),
                Reading(key: "Upload", value: Format.rate(n.upBytesPerSecond, bits: bits), sources: [.metric(.networkUp)], unit: .networkRate, beside: "Download"),
            ],
            blocks: [
                Block(title: "Connection", content: .rows, rows: connection),
                Block(
                    title: "Since Heron started", content: .rows,
                    rows: [
                        Row(row: PanelRow(key: "Downloaded", value: Format.bytes(n.sessionDown))), Row(row: PanelRow(key: "Uploaded", value: Format.bytes(n.sessionUp))),
                    ]),
            ])
    }

    @MainActor private static func battery(_ s: Snapshot, _ settings: AppSettings) -> DetailPageModel? {
        guard let b = s.battery, b.present else { return nil }
        // The panel's rows, by name: each goes to the strip or to a list, never both.
        let rows = PanelRows.battery(s, unit: settings.temperatureUnit)
        func row(_ key: String) -> PanelRow? { rows.first { $0.key == key } }
        var readings = [share("Charge", b.percent, .battery, note: BatteryStatus.text(b), alert: Warnings.isLow(b) ? Theme.warning : nil)]
        if let w = b.watts {
            readings.append(Reading(key: w < 0 ? "Charging at" : "Power draw", value: Format.watts(abs(w)), sources: [.metric(.batteryPower)], unit: .watts))
        }
        if let t = s.batteryCelsius { readings.append(temperature("Temperature", t, .batteryTemperature, settings)) }
        if let h = b.maxCapacityFraction {
            readings.append(
                share("Health", h, .batteryHealth, note: b.condition ?? "Maximum capacity", alert: row("Health").flatMap { $0.valueColor == .primary ? nil : $0.valueColor }))
        }
        var health = [row("Condition"), row("Cycle count")].compactMap { $0 }.map { Row(row: $0) }
        // macOS sets the limit; Heron only reads it.
        if let limit = b.chargeLimit {
            health.append(Row(row: PanelRow(key: "Charge limit", value: Format.percent(limit)), action: .batterySettings))
        } else if let off = row("Charge limit") {
            health.append(Row(row: off, action: .batterySettings))
        } else {
            health.append(Row(row: PanelRow(key: "Charge limit", value: ""), action: .batterySettings))
        }
        var power = [row("Power adapter")].compactMap { $0 }.map { Row(row: $0) }
        if let minutes = b.minutesRemaining { power.append(Row(row: PanelRow(key: b.isCharging ? "Time to full" : "Time left", value: Format.minutes(minutes)))) }
        return DetailPageModel(
            part: .battery,
            about: [b.isCharging ? "Charging" : b.onAC ? "On power adapter" : "On battery", b.chargeLimit.map { "\(Format.percent($0)) limit" }].compactMap { $0 }
                .joined(separator: " · "),
            readings: readings, blocks: [Block(title: "Battery", content: .rows, rows: health), Block(title: "Power", content: .rows, rows: power)])
    }

    @MainActor private static func sensors(_ s: Snapshot, _ settings: AppSettings) -> DetailPageModel? {
        let visible = s.sensors.filter { $0.isKnown || !settings.hideUnknownSensors }
        guard !visible.isEmpty || !s.fans.isEmpty else { return nil }
        var readings: [Reading] = []
        if let h = s.hottest { readings.append(temperature("Hottest", h.celsius, .temperature, note: h.name, settings)) }
        if let c = SensorSummary.value(.cpu, in: s) { readings.append(temperature("CPU", c, .cpuTemperature, note: "Its sensors’ average", settings)) }
        if let c = SensorSummary.value(.gpu, in: s) { readings.append(temperature("GPU", c, .sensorGPU, note: "Its sensors’ average", settings)) }
        // No fans: no fans reading. The number is the menu bar's: every fan's average.
        if let state = FanSummary.state(s.fans), let rpm = FanSummary.rpm(s.fans) {
            let most = s.fans.map(\.maxRPM).max() ?? 0
            readings.append(
                Reading(
                    key: "Fans", value: Format.rpm(rpm), alert: state == .nearMax ? Theme.warning : nil,
                    note: state.rawValue + (s.fans.count > 1 ? " · average of \(s.fans.count)" : ""), sources: s.fans.map { .item(ItemKey(.fanRPM, id: $0.id)) }, unit: .rpm,
                    top: most > 0 ? most : nil))
        }
        if let w = s.power?.package { readings.append(Reading(key: "Package", value: Format.watts(w), note: "The chip’s power", sources: [.metric(.power)], unit: .watts)) }
        var blocks: [Block] = []
        let groups = SensorSummary.hottestFirst(SensorSummary.groups(visible)).map { item in
            Row(
                row: PanelRow(
                    key: item.group.rawValue, value: Format.temperature(item.celsius, unit: settings.temperatureUnit), valueColor: Warnings.color(celsius: item.celsius),
                    history: HistoryItem(
                        part: .sensors, metric: .sensor(item.group), title: "\(item.group.rawValue) temperature", unit: .temperature, color: Theme.warning)),
                fraction: item.celsius / Warnings.barScaleCelsius)
        }
        if !groups.isEmpty {
            blocks.append(Block(title: "Temperatures", caption: settings.hideUnknownSensors ? "Named sensors" : "Every sensor", content: .bars, rows: groups))
        }
        if !s.fans.isEmpty {
            let rows = zip(PanelRows.fans(s), s.fans).map { Row(row: $0, fraction: $1.maxRPM > 0 ? $1.rpm / $1.maxRPM : nil, fan: $1) }
            blocks.append(Block(title: "Fans", caption: s.fans.contains { $0.maxRPM > 0 } ? "Of their maximum" : nil, content: .bars, rows: rows))
        }
        let power = PanelRows.power(s).map { Row(row: $0) }
        if !power.isEmpty { blocks.append(Block(title: "Power", content: .rows, rows: power)) }
        let named = s.sensors.filter(\.isKnown).count
        let about = [s.fans.isEmpty ? nil : s.fans.count == 1 ? "1 fan" : "\(s.fans.count) fans", named == 0 ? nil : "\(named) named sensors"]
        return DetailPageModel(part: .sensors, about: about.compactMap { $0 }.joined(separator: " · "), readings: readings, blocks: blocks)
    }

    /// A list of apps, its bars measured against the first; none without a reading.
    private static func processes(_ title: String, caption: String?, _ rows: [ProcessList.Row]) -> [Block] {
        let top = max(rows.map(\.amount).max() ?? 0, 1e-9)
        guard !rows.isEmpty else { return [] }
        return [
            Block(
                title: title, caption: caption, content: .bars, rows: rows.map { Row(row: PanelRow(key: $0.name, value: $0.value), fraction: $0.amount / top, process: $0) })
        ]
    }

    // MARK: What the chart draws

    /// The chart's subject: its name, its value now and its histories.
    struct Focus {
        struct Line {
            var name: String
            var value: String
            var sources: [HistorySource]
            /// A core's place, drawn from the cores' own history.
            var core: Int?
            var factor = 1.0
        }
        var lead: Line
        /// The faint second line, on the same scale.
        var second: Line?
        var note: String?
        var alert: Color?
        var unit: HistoryItem.Unit
        var top: Double?
    }

    /// What `selection` draws; the first reading when it is gone (a core or a row no longer shown).
    /// Nil for a page with no reading to draw.
    func focus(_ selection: PageSelection?, _ s: Snapshot) -> Focus? {
        switch selection {
        case .core(let i):
            if let cores = s.cpu?.cores, cores.indices.contains(i), blocks.contains(where: { $0.content == .cores }) {
                let kind = cores[i].kind == .efficiency ? "Efficiency core " : cores[i].kind == .performance ? "Performance core " : ""
                return Focus(
                    lead: .init(name: kind + Self.coreNames(cores)[i], value: Format.percent(cores[i].load), sources: [], core: i), note: "Click it again to go back",
                    unit: .percent, top: 1)
            }
        case .row(let item):
            if let row = blocks.flatMap(\.rows).first(where: { $0.row.history == item })?.row {
                return Focus(
                    lead: .init(name: item.title, value: row.value, sources: [item.source]), note: "Click it again to go back",
                    alert: row.valueColor == .primary ? nil : row.valueColor, unit: item.unit,
                    top: item.unit == .percent ? 1 : item.unit == .temperature ? Warnings.barScaleCelsius : nil)
            }
        case .reading, nil: break
        }
        var picked: Reading?
        if case .reading(let key) = selection { picked = readings.first { $0.key == key } }
        guard let reading = picked ?? readings.first else { return nil }
        func line(_ r: Reading) -> Focus.Line { .init(name: r.key, value: r.value, sources: r.sources, factor: r.factor) }
        return Focus(
            lead: line(reading), second: reading.beside.flatMap { key in readings.first { $0.key == key } }.map(line), note: reading.note, alert: reading.alert,
            unit: reading.unit, top: reading.top)
    }
}

// MARK: - The hardware page

/// A hardware page: Usage (one chart, the readings under it that it draws, then the lists), or
/// Settings: the menu bar item, the dropdown card and the panel of this part (`PageOptions`).
public struct DetailPage: View {
    var part: OverviewPart
    /// Readings to draw instead of the monitor's latest (heron-snap).
    var snapshot: Snapshot?
    /// The page is on its Settings side.
    @Binding var options: Bool
    /// Opens the Menu bar page with an item selected, and Overview's Edit.
    var links: PageLinks
    @State private var selection: PageSelection?
    public init(part: OverviewPart, snapshot: Snapshot? = nil, options: Binding<Bool> = .constant(false), links: PageLinks = PageLinks()) {
        self.init(part: part, snapshot: snapshot, options: options, links: links, selection: nil)
    }
    /// `selection`: what the chart starts on (heron-snap, the tests).
    init(part: OverviewPart, snapshot: Snapshot? = nil, options: Binding<Bool> = .constant(false), links: PageLinks = PageLinks(), selection: PageSelection?) {
        self.part = part; self.snapshot = snapshot; _options = options; self.links = links
        _selection = State(initialValue: selection)
    }
    /// The page with its chart on core `core` (heron-snap).
    public init(part: OverviewPart, snapshot: Snapshot? = nil, core: Int) { self.init(part: part, snapshot: snapshot, selection: .core(core)) }
    @Environment(Monitor.self) private var monitor
    @Environment(AppSettings.self) private var settings

    static let padding: CGFloat = 24
    /// The chart grows with the window up to here; a page taller than this scrolls or leaves room.
    private static let tallest: CGFloat = 860

    public var body: some View {
        let s = snapshot ?? monitor.snapshot
        let model = DetailPageModel.make(part, s, settings)
        GeometryReader { geo in
            let width = max(0, geo.size.width - 2 * Self.padding)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    PageHeading(label: model?.about ?? "Hardware", title: part.pageTitle) {
                        CompactSegments(title: "Usage or settings", selection: $options, options: [(false, "Usage"), (true, "Settings")], size: 13)
                    }
                    if options {
                        PageOptions(part: part, snapshot: s, width: width, links: links)
                    } else if let model {
                        PageUsage(model: model, snapshot: s, width: width, selection: $selection).opacity(s.awaitingReadings ? 0 : 1)
                    }
                }
                .padding(.horizontal, Self.padding).padding(.vertical, 20)
                .frame(maxWidth: .infinity, minHeight: min(geo.size.height, Self.tallest), alignment: .topLeading)
            }
        }
    }
}

/// Where a hardware page's Settings side leads: what it does not hold itself.
public struct PageLinks {
    var menuBar: (MenuItemKind) -> Void
    var overviewEdit: () -> Void
    public init(menuBar: @escaping (MenuItemKind) -> Void = { _ in }, overviewEdit: @escaping () -> Void = {}) {
        self.menuBar = menuBar; self.overviewEdit = overviewEdit
    }
}
