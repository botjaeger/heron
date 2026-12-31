import HeronCore
import SwiftUI

// The Heron window's hardware pages (Apple HIG boards): one generic page per hardware section: one
// chart, the readings that drive it, then lists; what it shows is chosen in the header's View
// Options. Built from the panels' own helpers (`PanelRows`, `SensorSummary`, `FanSummary`,
// `Warnings`), so a reading reads the same in the menu bar, the popover, its panel and here.

// MARK: - What a hardware page shows

/// What the page's chart draws: one of the readings under it, a core, or a row of a list below.
enum PageSelection: Hashable {
    case reading(String)
    case core(Int)
    case row(HistoryItem)
}

/// One hardware page, a pure function of the readings and settings (tests check it):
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
        var id: String { row.key }
    }

    /// A sheet under the chart.
    struct Block: Identifiable {
        enum Content {
            /// Every core as a bar, in its kind's group.
            case cores
            /// Rows over a bar each.
            case bars
            /// Rows alone.
            case rows
        }
        var title: String
        var caption: String?
        var content: Content
        var rows: [Row] = []
        /// Every row, behind a button under the ones shown first ("Show All 114 Sensors").
        var all: [Row] = []
        var allTitle = ""
        var id: String { title }
    }

    var part: OverviewPart
    /// The line over the title: what this Mac has.
    var about: String
    var readings: [Reading]
    /// Readings with a small chart of their own under the page's (Graphics' temperature and power).
    var charts: [Reading] = []
    var blocks: [Block]

    /// The chart's colour.
    var color: Color { part.color }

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
        var readings = [share("All Cores", cpu.total, .cpu, note: "User \(Format.percent(cpu.user)), system \(Format.percent(cpu.system))")]
        let eff = cpu.cores.averageLoad(of: .efficiency), perf = cpu.cores.averageLoad(of: .performance)
        func clock(_ mhz: Double?, _ kind: CoreLoad.Kind) -> String {
            let n = cpu.cores.filter { $0.kind == kind }.count
            return "\(n) cores" + (mhz.map { ", \(Format.gigahertz($0))" } ?? "")
        }
        if let perf { readings.append(share("Performance", perf, .cpuPerformance, note: clock(s.clocks?.performanceMHz, .performance), beside: eff == nil ? nil : "Efficiency")) }
        if let eff { readings.append(share("Efficiency", eff, .cpuEfficiency, note: clock(s.clocks?.efficiencyMHz, .efficiency), beside: perf == nil ? nil : "Performance")) }
        if let c = SensorSummary.value(.cpu, in: s) { readings.append(temperature("Temperature", c, .cpuTemperature, note: "Average of its sensors", settings)) }
        if let load = cpu.loadAverage.first {
            let later = cpu.loadAverage.dropFirst().map { String(format: "%.2f", $0) }.joined(separator: " and ")
            readings.append(
                Reading(
                    key: "Load Average", value: String(format: "%.2f", load), note: later.isEmpty ? nil : "Then \(later)", sources: [.metric(.loadAverage)], unit: .number,
                    top: cpu.cores.isEmpty ? nil : max(Double(cpu.cores.count), load)))
        }
        var blocks: [Block] = []
        if settings.showCores, !cpu.cores.isEmpty { blocks.append(Block(title: "Cores", content: .cores)) }
        if settings.showCPUProcesses {
            blocks += processes(
                "Top Processes", caption: "100% is one core",
                s.topCPU.map { ProcessList.Row(name: $0.title, value: ProcessList.percent($0.cpu), amount: $0.cpu, pid: $0.pid) })
        }
        return DetailPageModel(
            part: .cpu, about: "\(SystemInfo.shortChip(SystemInfo.chipName)), \(cpu.cores.isEmpty ? SystemInfo.logicalCores : cpu.cores.count) cores", readings: readings,
            blocks: blocks)
    }

    @MainActor private static func gpu(_ s: Snapshot, _ settings: AppSettings) -> DetailPageModel? {
        guard let gpu = s.gpu else { return nil }
        // Usage leads: the number the menu bar, the card and the panel show.
        var readings = [share("Usage", gpu.device, .gpu)]
        if let r = gpu.renderer { readings.append(share("Renderer", r, .gpuRenderer, beside: gpu.tiler == nil ? nil : "Tiler")) }
        if let t = gpu.tiler { readings.append(share("Tiler", t, .gpuTiler, beside: gpu.renderer == nil ? nil : "Renderer")) }
        var charts: [Reading] = []
        if let c = SensorSummary.value(.gpu, in: s) { charts.append(temperature("Temperature", c, .sensorGPU, note: "Average of its sensors", settings)) }
        if let w = s.power?.gpu { charts.append(Reading(key: "Power", value: Format.watts(w), sources: [.metric(.gpuPower)], unit: .watts)) }
        return DetailPageModel(part: .gpu, about: SystemInfo.shortChip(SystemInfo.chipName), readings: readings, charts: charts, blocks: [])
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
                key: "Used", value: Format.bytes(m.used), note: "Of \(MemorySummary.installed(m.total))", sources: [.metric(.memory)], unit: .bytes, top: total, factor: total),
            Reading(
                key: "Cached Files", value: Format.bytes(m.cached), note: "Given back when needed", sources: [.metric(.memoryCached)], unit: .bytes, top: total),
            Reading(key: "Swap", value: Format.bytes(m.swapUsed), note: "Kept on the disk", sources: [.metric(.swapUsed)], unit: .bytes),
        ]
        let parts = [m.app, m.wired, m.compressed, m.cached, m.free]
        var blocks = [
            Block(
                title: "What Fills It", caption: MemorySummary.installed(m.total), content: .bars,
                rows: zip(PanelRows.memoryParts(s), parts).map { row, bytes in
                    // Every bar in the page's colour: the parts are told apart by their names here.
                    var row = row
                    row.dot = nil
                    return Row(row: row, fraction: total > 0 ? Double(bytes) / total : 0)
                })
        ]
        if settings.showMemoryProcesses {
            blocks += processes(
                "Largest Apps", caption: nil, s.topMemory.map { ProcessList.Row(name: $0.title, value: Format.bytes($0.memory), amount: Double($0.memory), pid: $0.pid) })
        }
        return DetailPageModel(part: .memory, about: "\(MemorySummary.installed(m.total)) unified memory", readings: readings, blocks: blocks)
    }

    @MainActor private static func disk(_ s: Snapshot, _ settings: AppSettings) -> DetailPageModel? {
        let s = s.showing(settings.overviewDrives)
        guard let d = s.disk else { return nil }
        var readings = [
            Reading(key: "Read", value: Format.rate(d.readBytesPerSecond), sources: [.metric(.diskRead)], unit: .rate, beside: "Write"),
            Reading(key: "Write", value: Format.rate(d.writeBytesPerSecond), sources: [.metric(.diskWrite)], unit: .rate, beside: "Read"),
        ]
        if let c = SensorSummary.value(.ssd, in: s) { readings.append(temperature("SSD Temperature", c, .sensorSSD, settings)) }
        var blocks: [Block] = []
        // Free space is said once, over the title: the volumes say how much each one uses.
        let volumes = d.volumes.map { v in
            let used = OverviewSection.usedOf(v.used, v.total)
            return Row(
                row: PanelRow(
                    key: v.name, value: "\(used.number) \(used.unit) used", valueColor: Warnings.color(volume: v), hint: "\(v.format), \(v.isInternal ? "internal" : "external")"),
                fraction: v.usedFraction)
        }
        if !volumes.isEmpty { blocks.append(Block(title: "Volumes", caption: volumes.count > 1 ? "\(volumes.count) volumes" : nil, content: .bars, rows: volumes)) }
        let totals = [("Read", d.bytesReadSinceBoot), ("Written", d.bytesWrittenSinceBoot)].compactMap { key, bytes in
            bytes.map { Row(row: PanelRow(key: key, value: Format.bytes($0))) }
        }
        if !totals.isEmpty {
            blocks.append(Block(title: "Since the Mac Started", caption: SystemInfo.bootDate.map { Format.uptime(since: $0, now: s.date) }, content: .rows, rows: totals))
        }
        let about = DriveSummary.main(s).map {
            (volumes.count > 1 ? "\($0.name), " : "") + "\(Format.diskBytes($0.available)) free of \(Format.diskBytes($0.total))"
        }
        return DetailPageModel(part: .disk, about: about ?? "Hardware", readings: readings, blocks: blocks)
    }

    @MainActor private static func network(_ s: Snapshot, _ settings: AppSettings) -> DetailPageModel? {
        guard let n = s.network else { return nil }
        let bits = settings.networkInBits
        var connection = PanelRows.networkAddress(s).map { Row(row: $0) }
        if settings.showPublicIP { connection.append(Row(row: PanelRow(key: "Public IP", value: "", hint: "Asks a web service"), action: .publicIP)) }
        return DetailPageModel(
            part: .network, about: [n.interfaceKind, n.interface].compactMap { $0 }.joined(separator: ", "),
            readings: [
                Reading(
                    key: "Download", value: Format.rate(n.downBytesPerSecond, bits: bits), sources: [.metric(.networkDown)], unit: .networkRate, beside: "Upload"),
                Reading(key: "Upload", value: Format.rate(n.upBytesPerSecond, bits: bits), sources: [.metric(.networkUp)], unit: .networkRate, beside: "Download"),
            ],
            blocks: [
                Block(title: "Connection", content: .rows, rows: connection),
                Block(
                    title: "Since Heron Started", content: .rows,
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
        var readings = [share("Charge", b.percent, .battery, note: BatteryStatus.sentence(b), alert: Warnings.isLow(b) ? Theme.warning : nil)]
        if let w = b.watts {
            readings.append(Reading(key: w < 0 ? "Charging At" : "Power Draw", value: Format.watts(abs(w)), sources: [.metric(.batteryPower)], unit: .watts))
        }
        if let t = s.batteryCelsius { readings.append(temperature("Temperature", t, .batteryTemperature, settings)) }
        if let h = b.maxCapacityFraction {
            readings.append(
                share("Health", h, .batteryHealth, note: b.condition ?? "Maximum capacity", alert: row("Health").flatMap { $0.valueColor == .primary ? nil : $0.valueColor }))
        }
        var health = [row("Condition"), row("Cycle Count")].compactMap { $0 }.map { Row(row: $0) }
        // macOS sets the limit; Heron only reads it.
        if let limit = b.chargeLimit {
            health.append(Row(row: PanelRow(key: "Charge Limit", value: Format.percent(limit)), action: .batterySettings))
        } else if let off = row("Charge Limit") {
            health.append(Row(row: off, action: .batterySettings))
        } else {
            health.append(Row(row: PanelRow(key: "Charge Limit", value: ""), action: .batterySettings))
        }
        var power = [row("Power Adapter")].compactMap { $0 }.map { Row(row: $0) }
        if let minutes = b.minutesRemaining { power.append(Row(row: PanelRow(key: b.isCharging ? "Time to Full" : "Time Left", value: Format.minutes(minutes)))) }
        return DetailPageModel(
            part: .battery,
            about: [b.isCharging ? "Charging" : b.onAC ? "On power adapter" : "On battery", b.chargeLimit.map { "\(Format.percent($0)) limit" }].compactMap { $0 }
                .joined(separator: ", "),
            readings: readings, blocks: [Block(title: "Battery", content: .rows, rows: health), Block(title: "Power", content: .rows, rows: power)])
    }

    @MainActor private static func sensors(_ s: Snapshot, _ settings: AppSettings) -> DetailPageModel? {
        let visible = s.sensors.filter { $0.isKnown || !settings.hideUnknownSensors }
        guard !visible.isEmpty || !s.fans.isEmpty else { return nil }
        var readings: [Reading] = []
        if let h = s.hottest { readings.append(temperature("Hottest", h.celsius, .temperature, note: h.name, settings)) }
        if let c = SensorSummary.value(.cpu, in: s) { readings.append(temperature("CPU", c, .cpuTemperature, note: "Average of its sensors", settings)) }
        if let c = SensorSummary.value(.gpu, in: s) { readings.append(temperature("GPU", c, .sensorGPU, note: "Average of its sensors", settings)) }
        // No fans: no fans reading. The number is the menu bar's: every fan's average.
        if let state = FanSummary.state(s.fans), let rpm = FanSummary.rpm(s.fans) {
            let most = s.fans.map(\.maxRPM).max() ?? 0
            readings.append(
                Reading(
                    key: "Fans", value: Format.rpm(rpm), alert: state == .nearMax ? Theme.warning : nil,
                    note: s.fans.count > 1 ? "Average of \(s.fans.count)" : state.rawValue, sources: s.fans.map { .item(ItemKey(.fanRPM, id: $0.id)) }, unit: .rpm,
                    top: most > 0 ? most : nil))
        }
        if let w = s.power?.package { readings.append(Reading(key: "Package Power", value: Format.watts(w), note: "The chip’s power", sources: [.metric(.power)], unit: .watts)) }
        var blocks: [Block] = []
        let groups = SensorSummary.hottestFirst(SensorSummary.groups(visible)).map { item in
            Row(
                row: PanelRow(
                    key: item.group.rawValue, value: Format.temperature(item.celsius, unit: settings.temperatureUnit), valueColor: Warnings.color(celsius: item.celsius),
                    history: HistoryItem(
                        part: .sensors, metric: .sensor(item.group), title: "\(item.group.rawValue) temperature", unit: .temperature, color: Theme.fan)),
                fraction: item.celsius / Warnings.barScaleCelsius)
        }
        if !groups.isEmpty {
            let all = visible.sorted { $0.celsius > $1.celsius }.map {
                Row(
                    row: PanelRow(key: $0.name, value: Format.temperature($0.celsius, unit: settings.temperatureUnit), valueColor: Warnings.color(celsius: $0.celsius)),
                    fraction: $0.celsius / Warnings.barScaleCelsius)
            }
            blocks.append(
                Block(
                    title: "Temperatures", caption: settings.hideUnknownSensors ? "Named sensors" : "Every sensor", content: .bars, rows: groups,
                    all: all.count > groups.count ? all : [], allTitle: "Show All \(all.count) Sensors"))
        }
        if !s.fans.isEmpty {
            let rows = zip(PanelRows.fans(s), s.fans).map { Row(row: $0, fraction: $1.maxRPM > 0 ? $1.rpm / $1.maxRPM : nil) }
            blocks.append(Block(title: "Fans", caption: s.fans.contains { $0.maxRPM > 0 } ? "Of their maximum" : nil, content: .bars, rows: rows))
        }
        let power = PanelRows.power(s).map { Row(row: $0) }
        if !power.isEmpty { blocks.append(Block(title: "Power", content: .rows, rows: power)) }
        let named = s.sensors.filter(\.isKnown).count
        let about = [s.fans.isEmpty ? nil : s.fans.count == 1 ? "1 fan" : "\(s.fans.count) fans", named == 0 ? nil : "\(named) named sensors"]
        return DetailPageModel(part: .sensors, about: about.compactMap { $0 }.joined(separator: ", "), readings: readings, blocks: blocks)
    }

    /// A list of apps, its bars measured against the first; none without a reading.
    private static func processes(_ title: String, caption: String?, _ rows: [ProcessList.Row]) -> [Block] {
        let top = max(rows.map(\.amount).max() ?? 0, 1e-9)
        guard !rows.isEmpty else { return [] }
        return [
            Block(
                title: title, caption: caption, content: .bars, rows: rows.map { Row(row: PanelRow(key: $0.name, value: $0.value), fraction: $0.amount / top) })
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
        return focus(on: reading)
    }

    /// A reading's own chart.
    func focus(on reading: Reading) -> Focus {
        func line(_ r: Reading) -> Focus.Line { .init(name: r.key, value: r.value, sources: r.sources, factor: r.factor) }
        return Focus(
            lead: line(reading), second: reading.beside.flatMap { key in readings.first { $0.key == key } }.map(line), note: reading.note, alert: reading.alert,
            unit: reading.unit, top: reading.top)
    }
}

// MARK: - The hardware page

/// A hardware page: one chart, the readings under it that it draws, then the lists.
public struct DetailPage: View {
    var part: OverviewPart
    /// Readings to draw instead of the monitor's latest (heron-snap).
    var snapshot: Snapshot?
    @State private var selection: PageSelection?
    public init(part: OverviewPart, snapshot: Snapshot? = nil) { self.init(part: part, snapshot: snapshot, selection: nil) }
    /// `selection`: what the chart starts on (heron-snap, the tests).
    init(part: OverviewPart, snapshot: Snapshot? = nil, selection: PageSelection?) {
        self.part = part; self.snapshot = snapshot
        _selection = State(initialValue: selection)
    }
    @Environment(Monitor.self) private var monitor
    @Environment(AppSettings.self) private var settings

    /// The chart grows with the window up to here; a page taller than this scrolls or leaves room.
    private static let tallest: CGFloat = 860

    public var body: some View {
        let s = snapshot ?? monitor.snapshot
        PageScroll(tallest: Self.tallest) { width in
            if let model = DetailPageModel.make(part, s, settings) {
                PageUsage(model: model, snapshot: s, width: width, selection: $selection).opacity(s.awaitingReadings ? 0 : 1)
            }
        }
    }
}
