import HeronCore
import SwiftUI

// The Heron window's pages (Main mockup): Overview, and one generic detail page per hardware
// section built from the panels' own helpers (`PanelRows`, `SensorSummary`, `FanSummary`,
// `Warnings`), so a reading reads the same in the menu bar, the popover, its panel and here.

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

// MARK: - What a detail page shows

/// One hardware page's content, a pure function of the readings and settings (tests check it):
/// the big number, the chart's series, the stat cards, the Details rows and the list beside them.
/// A reading this Mac does not give is left out, never drawn as a placeholder.
struct DetailPageModel {
    struct Series {
        var title: String
        var source: HistorySource
    }

    struct Stat: Identifiable {
        var key: String
        var value: String
        var valueColor: Color = .primary
        var note: String?
        /// Sensors' fans card: what the fans do, and one glyph per fan.
        var fans: [Fan] = []
        var id: String { key }
    }

    var part: OverviewPart
    var big: String
    var bigColor: Color
    var chartLabel: String
    /// One series, or two with a legend (the second drawn softer). Both on one scale.
    var series: [Series]
    var unit: HistoryItem.Unit
    var stats: [Stat]
    var details: [PanelRow]
    /// The list beside Details: its title, the note at its right, and either apps or rows.
    var listTitle: String?
    var caption: String?
    var processes: [ProcessList.Row] = []
    var listRows: [PanelRow] = []
    var showsCores = false
    /// Battery: "Open Battery Settings…" in the heading.
    var batterySettings = false

    /// The chart's colour; disk and battery have none of their own in the text colour, so use theirs.
    var color: Color { part == .battery ? Theme.memory : part == .sensors ? Theme.fan : part.color }

    /// The note under the charge limit: macOS sets it, Heron only reads it.
    static let chargeLimitNote = "Set by macOS in System Settings › Battery › Charging"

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

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    @MainActor static func make(_ part: OverviewPart, _ s: Snapshot, _ settings: AppSettings) -> DetailPageModel? {
        let unit = settings.temperatureUnit
        func temperature(_ celsius: Double) -> String { Format.temperature(celsius, unit: unit) }
        switch part {
        case .cpu:
            guard let cpu = s.cpu else { return nil }
            let eff = cpu.cores.averageLoad(of: .efficiency), perf = cpu.cores.averageLoad(of: .performance)
            var stats: [Stat] = []
            for (kind, load) in [(CoreLoad.Kind.efficiency, eff), (.performance, perf)] {
                guard let load else { continue }
                let n = cpu.cores.filter { $0.kind == kind }.count
                stats.append(Stat(key: "\(n) \(kind == .efficiency ? "Efficiency" : "Performance") cores", value: Format.percent(load)))
            }
            if let c = SensorSummary.value(.cpu, in: s) { stats.append(Stat(key: "Temperature", value: temperature(c), valueColor: Warnings.color(celsius: c))) }
            var details = PanelRows.cpuDetails(s, unit: unit)
            if let eff {
                details.append(
                    PanelRow(
                        key: "Efficiency cores", value: Format.percent(eff),
                        history: HistoryItem(part: .cpu, metric: .cpuEfficiency, title: "Efficiency cores", unit: .percent, color: Theme.cpu)))
            }
            if let perf {
                details.append(
                    PanelRow(
                        key: "Performance cores", value: Format.percent(perf),
                        history: HistoryItem(part: .cpu, metric: .cpuPerformance, title: "Performance cores", unit: .percent, color: Theme.cpu)))
            }
            let both = eff != nil && perf != nil
            return DetailPageModel(
                part: part, big: Format.percent(cpu.total), bigColor: Theme.cpu, chartLabel: "Usage",
                series: both
                    ? [Series(title: "Performance cores", source: .metric(.cpuPerformance)), Series(title: "Efficiency cores", source: .metric(.cpuEfficiency))]
                    : [Series(title: "Usage", source: .metric(.cpu))],
                unit: .percent, stats: stats, details: details,
                listTitle: settings.showCPUProcesses ? "Top processes" : nil, caption: "100% = one core",
                processes: settings.showCPUProcesses
                    ? s.topCPU.map { ProcessList.Row(name: $0.title, value: String(format: "%.1f%%", $0.cpu * 100), amount: $0.cpu, pid: $0.pid) } : [],
                showsCores: !cpu.cores.isEmpty)
        case .gpu:
            guard let gpu = s.gpu else { return nil }
            var stats: [Stat] = []
            if let r = gpu.renderer { stats.append(Stat(key: "Renderer", value: Format.percent(r))) }
            if let t = gpu.tiler { stats.append(Stat(key: "Tiler", value: Format.percent(t))) }
            if let c = SensorSummary.value(.gpu, in: s) { stats.append(Stat(key: "Temperature", value: temperature(c), valueColor: Warnings.color(celsius: c))) }
            let split = gpu.renderer != nil && gpu.tiler != nil
            return DetailPageModel(
                part: part, big: Format.percent(gpu.device), bigColor: Theme.gpu, chartLabel: "Usage",
                series: split
                    ? [Series(title: "Renderer", source: .metric(.gpuRenderer)), Series(title: "Tiler", source: .metric(.gpuTiler))]
                    : [Series(title: "Usage", source: .metric(.gpu))],
                unit: .percent, stats: stats, details: PanelRows.gpuDetails(s, unit: unit), listTitle: nil, caption: nil)
        case .memory:
            guard let m = s.memory else { return nil }
            let big = m.pressurePercent ?? m.usedFraction
            return DetailPageModel(
                part: part, big: Format.percent(big), bigColor: pressureColor(m.pressure), chartLabel: m.pressurePercent != nil ? "Pressure" : "Used",
                series: [Series(title: m.pressurePercent != nil ? "Pressure" : "Used", source: .metric(m.pressurePercent != nil ? .memoryPressure : .memory))],
                unit: .percent,
                stats: [
                    Stat(key: "Used", value: Format.bytes(m.used), note: "of \(Format.bytes(m.total)) installed"), Stat(key: "Cached", value: Format.bytes(m.cached)),
                    Stat(key: "Swap", value: Format.bytes(m.swapUsed)),
                ],
                details: PanelRows.memoryParts(s) + [PanelRows.swap(m)],
                listTitle: settings.showMemoryProcesses ? "Largest apps" : nil, caption: nil,
                processes: settings.showMemoryProcesses
                    ? s.topMemory.map { ProcessList.Row(name: $0.title, value: Format.bytes($0.memory), amount: Double($0.memory), pid: $0.pid) } : [])
        case .disk:
            guard let d = s.disk else { return nil }
            // The startup disk's size first, as Memory says how much is installed.
            var stats = s.rootVolume.map { [Stat(key: "Capacity", value: Format.diskBytes($0.total), note: $0.name)] } ?? []
            stats += [
                Stat(key: "Read", value: Format.rate(d.readBytesPerSecond)), Stat(key: "Write", value: Format.rate(d.writeBytesPerSecond)),
            ]
            if let c = SensorSummary.value(.ssd, in: s) { stats.append(Stat(key: "SSD temperature", value: temperature(c), valueColor: Warnings.color(celsius: c))) }
            // Free space is the big number, once: the volumes list says how much each one uses.
            let volumes = d.volumes.map { v in
                let used = OverviewSection.usedOf(v.used, v.total)
                return PanelRow(
                    key: v.name, value: "\(used.number) \(used.unit) used", valueColor: Warnings.color(volume: v),
                    hint: "\(v.format) · \(v.isInternal ? "internal" : "external")")
            }
            return DetailPageModel(
                part: part, big: s.rootVolume.map { "\(Format.diskBytes($0.available)) free" } ?? Format.rate(d.readBytesPerSecond),
                bigColor: s.rootVolume.map { Warnings.color(volume: $0) } ?? .primary, chartLabel: "Activity",
                series: [Series(title: "Read", source: .metric(.diskRead)), Series(title: "Write", source: .metric(.diskWrite))],
                unit: .rate, stats: stats, details: PanelRows.diskTotals(s), listTitle: volumes.isEmpty ? nil : "Volumes", caption: nil, listRows: volumes)
        case .network:
            guard let n = s.network else { return nil }
            let bits = settings.networkInBits
            return DetailPageModel(
                part: part, big: Format.rate(n.downBytesPerSecond, bits: bits), bigColor: Theme.network, chartLabel: "Traffic",
                series: [Series(title: "Download", source: .metric(.networkDown)), Series(title: "Upload", source: .metric(.networkUp))],
                unit: .networkRate,
                stats: [
                    Stat(key: "Download", value: Format.rate(n.downBytesPerSecond, bits: bits)),
                    Stat(key: "Upload", value: Format.rate(n.upBytesPerSecond, bits: bits)),
                    Stat(key: "Since Heron started", value: "↓ \(Format.bytes(n.sessionDown))", note: "↑ \(Format.bytes(n.sessionUp)) sent"),
                ],
                details: PanelRows.networkSession(s, bits: bits).filter { $0.history != nil } + PanelRows.networkAddress(s)
                    + PanelRows.networkSession(s, bits: bits).filter { $0.history == nil },
                listTitle: nil, caption: nil)
        case .battery:
            guard let b = s.battery, b.present else { return nil }
            var stats: [Stat] = []
            if let limit = b.chargeLimit { stats.append(Stat(key: "Charge limit", value: Format.percent(limit), note: chargeLimitNote)) }
            if let t = s.batteryCelsius { stats.append(Stat(key: "Temperature", value: temperature(t), valueColor: Warnings.color(celsius: t))) }
            if let h = b.maxCapacityFraction { stats.append(Stat(key: "Health", value: Format.percent(h), note: b.condition)) }
            return DetailPageModel(
                part: part, big: Format.percent(b.percent), bigColor: Warnings.isLow(b) ? Theme.warning : Theme.memory, chartLabel: "Charge",
                series: [Series(title: "Charge", source: .metric(.battery))], unit: .percent, stats: stats,
                details: PanelRows.battery(s, unit: unit), listTitle: nil, caption: nil, batterySettings: true)
        case .sensors:
            let visible = s.sensors.filter { $0.isKnown || !settings.hideUnknownSensors }
            guard !visible.isEmpty || !s.fans.isEmpty else { return nil }
            let hottest = s.hottest.flatMap { h in visible.contains { $0.id == h.id } ? h : nil }
            var stats: [Stat] = []
            if let c = SensorSummary.value(.cpu, in: s) { stats.append(Stat(key: "CPU", value: temperature(c), valueColor: Warnings.color(celsius: c))) }
            if let c = SensorSummary.value(.gpu, in: s) { stats.append(Stat(key: "GPU", value: temperature(c), valueColor: Warnings.color(celsius: c))) }
            // No fans: no fans card.
            if let state = FanSummary.state(s.fans) {
                stats.append(Stat(key: "Fans", value: state.rawValue, valueColor: state == .nearMax ? Theme.warning : .primary, fans: s.fans))
            }
            let groups = SensorSummary.hottestFirst(SensorSummary.groups(visible)).map { item in
                PanelRow(
                    key: item.group.rawValue, value: temperature(item.celsius), valueColor: Warnings.color(celsius: item.celsius),
                    history: HistoryItem(part: .sensors, metric: .sensor(item.group), title: "\(item.group.rawValue) temperature", unit: .temperature, color: Theme.warning))
            }
            return DetailPageModel(
                part: part, big: hottest.map { temperature($0.celsius) } ?? FanSummary.rpm(s.fans).map(Format.rpm) ?? "",
                bigColor: hottest.map { Warnings.color(celsius: $0.celsius) } ?? .primary,
                chartLabel: hottest != nil ? "Hottest sensor" : "Fans",
                series: hottest != nil ? [Series(title: "Hottest sensor", source: .metric(.temperature))] : [],
                unit: .temperature, stats: stats, details: PanelRows.fans(s) + PanelRows.power(s),
                listTitle: groups.isEmpty ? nil : "Sensors", caption: groups.isEmpty ? nil : "hottest first", listRows: groups)
        case .ai:
            return nil
        }
    }
}

// MARK: - The detail page

/// A hardware page: heading with the range, the chart sheet beside the stat cards, each core's
/// last minute (Processor), then Details (a row with a history opens it inline, ›) beside the list.
public struct DetailPage: View {
    var part: OverviewPart
    /// Readings to draw instead of the monitor's latest (heron-snap).
    var snapshot: Snapshot?
    public init(part: OverviewPart, snapshot: Snapshot? = nil) { self.part = part; self.snapshot = snapshot }
    @Environment(Monitor.self) private var monitor
    @Environment(AppSettings.self) private var settings
    @Environment(AppServices.self) private var services

    public var body: some View {
        let s = snapshot ?? monitor.snapshot
        let model = DetailPageModel.make(part, s, settings)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeading(label: "Hardware", title: part.pageTitle) {
                    HStack(spacing: 10) {
                        if model?.batterySettings == true {
                            Button("Open Battery Settings…") { services.openURL(AppServices.batterySettings) }.buttonStyle(PaperButtonStyle()).fixedSize()
                        }
                        RangePicker(selection: settings.graphRange) { settings.graphRange = $0 }.fixedSize()
                    }
                }
                if let model {
                    content(model, s).opacity(s.awaitingReadings ? 0 : 1)
                }
            }
            .padding(.horizontal, 30).padding(.vertical, 26)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    @ViewBuilder private func content(_ model: DetailPageModel, _ s: Snapshot) -> some View {
        HStack(alignment: .top, spacing: 16) {
            PageChart(model: model, range: settings.graphRange)
            if !model.stats.isEmpty {
                VStack(spacing: 12) { ForEach(model.stats) { StatCard(stat: $0, color: model.color) } }
                    .frame(width: 168)
            }
        }
        if model.showsCores, let cores = s.cpu?.cores { CoreGrid(cores: cores, range: settings.graphRange) }
        let hasList = model.listTitle != nil && (!model.processes.isEmpty || !model.listRows.isEmpty || s.awaitingReadings)
        HStack(alignment: .top, spacing: 16) {
            if !model.details.isEmpty || part == .network {
                DetailRows(title: "Details", rows: model.details, range: settings.graphRange) {
                    if part == .network { PublicIPRow() }
                }
            }
            if hasList, let title = model.listTitle {
                if model.processes.isEmpty && !model.listRows.isEmpty {
                    DetailRows(title: title, caption: model.caption, rows: model.listRows, range: settings.graphRange) { EmptyView() }
                } else {
                    ProcessList(title: title, caption: model.caption, rows: model.processes, color: model.color, waiting: s.awaitingReadings)
                }
            }
        }
    }
}

/// Network's Public IP: the panel's row (it asks a web service, so only on a click).
private struct PublicIPRow: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AppServices.self) private var services

    var body: some View {
        if settings.showPublicIP {
            HStack(spacing: 8) {
                Text("Public IP")
                Text("asks a web service").font(.system(size: 12)).foregroundStyle(Theme.muted)
                Spacer()
                if let ip = services.publicIP {
                    Text(ip).font(Theme.number(14, weight: .semibold))
                } else {
                    Button("Look up") { services.fetchPublicIP() }.buttonStyle(.link).font(.system(size: 14, weight: .semibold))
                }
            }
            .font(.system(size: 14))
            .padding(.horizontal, 8).frame(minHeight: 36)
        }
    }
}

/// The chart sheet: the series' label and legend over the big number, the area chart filling
/// the sheet's foot with its scale, its time labels and the hover mark (local time).
struct PageChart: View {
    var model: DetailPageModel
    var range: AppSettings.GraphRange
    @Environment(Monitor.self) private var monitor
    @Environment(AppSettings.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hover: Double?

    var body: some View {
        let points = HistoryView.points(range)
        let values = model.series.map { monitor.history.series($0.source, seconds: range.rawValue, points: points) }
        let top = model.unit == .percent ? 1 : max(values.flatMap { $0 }.max() ?? 0, 0.0001) * 1.1
        VStack(alignment: .leading, spacing: 0) {
            // The label block and the big number centred on each other: on the number's baseline, the
            // block sat low under an empty band.
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(model.chartLabel) · last \(range.label)".uppercased())
                        .font(.system(size: 11, weight: .semibold)).tracking(11 * Paper.labelTracking).lineLimit(1)
                    if model.series.count > 1 {
                        HStack(spacing: 12) {
                            ForEach(Array(model.series.enumerated()), id: \.offset) { i, series in
                                HStack(spacing: 5) {
                                    RoundedRectangle(cornerRadius: 2).fill(i == 0 ? model.color : model.color.opacity(0.4))
                                        .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(model.color, lineWidth: i == 0 ? 0 : 1))
                                        .frame(width: 10, height: 10)
                                    Text(series.title).font(.system(size: 12)).lineLimit(1)
                                }
                            }
                        }
                    }
                }
                Spacer(minLength: 8)
                Text(model.big).font(Theme.display(40)).foregroundStyle(model.bigColor).lineLimit(1).minimumScaleFactor(0.5)
            }
            .padding(.horizontal, 20).padding(.top, 18)
            Spacer(minLength: 8)
            chart(values: values, top: top)
                .frame(height: 170)
            AxisLabels(labels: ["\(HistoryView.ago(range))", "now"]).padding(.horizontal, 12).padding(.vertical, 8)
        }
        .frame(maxWidth: .infinity, minHeight: 300, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: Paper.radius).fill(Theme.sheet)
                .overlay(RoundedRectangle(cornerRadius: Paper.radius).fill(model.color.opacity(0.07)))
                .paperShadow()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(model.chartLabel), last \(range.label)")
    }

    @ViewBuilder private func chart(values: [[Double]], top: Double) -> some View {
        let lead = values.first ?? []
        if lead.count > 1, let first = model.series.first {
            let coverage = TimeAxis.coverage(recorded: monitor.history.seconds(first.source), range: range.rawValue)
            GeometryReader { geo in
                let w = geo.size.width, h = geo.size.height
                ZStack(alignment: .topLeading) {
                    ChartGuides(top: true)
                    TimeCovered(fraction: coverage) {
                        ZStack {
                            Sparkline(values: lead, color: model.color, fixedMax: top, lineWidth: 2, fill: true)
                            if values.count > 1 { Sparkline(values: values[1], color: model.color.opacity(0.55), fixedMax: top, lineWidth: 1.5, fill: true) }
                        }
                    }
                    Text(HistoryView.text(top, model.unit, settings)).padding(.leading, 10).offset(y: 2)
                    Text(HistoryView.text(top / 2, model.unit, settings)).padding(.leading, 10).offset(y: h / 2 + 2)
                    if let i = hover.flatMap({ HistoryView.index(at: $0, count: lead.count, coverage: coverage) }) {
                        let n = lead.count
                        let x = w * (1 - coverage) + (n > 1 ? w * coverage * CGFloat(i) / CGFloat(n - 1) : w)
                        let ago = HistoryView.secondsAgo(index: i, count: n, span: coverage * Double(range.rawValue))
                        // A dot on every line, and a row per line in the readout.
                        let colors = [model.color, model.color.opacity(0.55)]
                        let dots = values.indices.compactMap { k -> (point: CGPoint, color: Color)? in
                            guard values[k].indices.contains(i) else { return nil }
                            return (CGPoint(x: x, y: h - h * CGFloat(min(1, max(0, values[k][i] / top)))), colors[min(k, colors.count - 1)])
                        }
                        let readout = zip(model.series, values).compactMap { series, v in
                            v.indices.contains(i) ? (values.count > 1 ? "\(series.title) " : "") + HistoryView.text(v[i], model.unit, settings) : nil
                        }
                        ChartHoverMark(
                            dots: dots, size: geo.size, stamp: ChartStamp.text(Date().addingTimeInterval(-ago), now: Date()), lines: readout
                        )
                        .transition(Motion.tipIn)
                    }
                }
                .animation(Motion.on(Motion.tip, reduce: reduceMotion), value: hover == nil)
                .font(.system(size: 11)).foregroundStyle(Theme.muted).monospacedDigit()
                .contentShape(Rectangle())
                .onContinuousHover(coordinateSpace: .local) { phase in
                    switch phase {
                    case .active(let p): hover = w > 0 ? Double(p.x / w) : nil
                    case .ended: hover = nil
                    }
                }
            }
        } else if !model.series.isEmpty {
            Text("Collecting…").font(.system(size: 12)).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Color.clear
        }
    }
}

/// A stat beside the chart: its name in small caps, the value in the display face, a note; the
/// fans card also turns one glyph per fan, at a pace that says what they do.
struct StatCard: View {
    var stat: DetailPageModel.Stat
    var color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(stat.key.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(11 * Paper.labelTracking).foregroundStyle(Theme.muted)
                // Whole, at the size of its siblings: shrunk to fit, "10 PERFORMANCE CORES" read smaller.
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Text(stat.value).font(Theme.display(22)).foregroundStyle(stat.valueColor).lineLimit(1).minimumScaleFactor(0.5)
            if let note = stat.note {
                Text(note).font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            if FanSummary.state(stat.fans) != nil {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(stat.fans) { fan in
                        HStack(spacing: 8) {
                            StateFan(turn: Motion.fanTurn(rpm: fan.rpm, maxRPM: fan.maxRPM), size: 24).foregroundStyle(Theme.fan)
                            Text(stat.fans.count > 1 ? "\(fan.name) \(Format.rpm(fan.rpm))" : Format.rpm(fan.rpm))
                                .font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
                        }
                    }
                }
                .padding(.top, 6)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperSheet(Theme.sheet)
        .accessibilityElement(children: .combine)
    }
}

/// The fan glyph turning once every `turn` seconds, following the fan's speed and easing to a new
/// one (`FanRamp`). Still when the fan is off, with Reduce Motion, and off screen: the timeline
/// only runs while it turns and is shown.
struct StateFan: View {
    var turn: Double?
    var size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    @State private var ramp = FanRamp()

    var body: some View {
        let still = reduceMotion || !shown || (turn == nil && ramp.rate(at: Date()) == 0)
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: still)) { context in
            HeronIconView(.fan, size: size).rotationEffect(.degrees(reduceMotion ? 0 : ramp.angle(at: context.date)))
        }
        .frame(width: size, height: size)
        .onAppear {
            shown = true
            ramp.set(rate: FanRamp.rate(turn: turn), at: Date())
        }
        .onDisappear { shown = false }
        .onChange(of: turn) { _, new in ramp.set(rate: FanRamp.rate(turn: new), at: Date()) }
        .accessibilityHidden(true)
    }
}

/// Processor: each core's load over the page's range, five to a row.
struct CoreGrid: View {
    var cores: [CoreLoad]
    var range: AppSettings.GraphRange
    @Environment(Monitor.self) private var monitor

    var body: some View {
        let names = DetailPageModel.coreNames(cores)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Each core").font(Theme.display(18))
                Spacer(minLength: 8)
                Text("Last \(range.label) · 100% at top" + (cores.contains { $0.kind != .unknown } ? " · E efficiency, P performance" : ""))
                    .font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.8)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 5), spacing: 12) {
                ForEach(Array(cores.enumerated()), id: \.offset) { i, core in
                    let tint = core.kind == .efficiency ? Theme.cpu.opacity(0.6) : Theme.cpu
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(names[i]).font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.cpu)
                            Spacer(minLength: 4)
                            Text(Format.percent(core.load)).font(Theme.number(14))
                        }
                        // Drawn over the part of the range recorded so far, like the page's chart.
                        let coverage = TimeAxis.coverage(recorded: monitor.history.coreSeconds, range: range.rawValue)
                        TimeCovered(fraction: coverage) {
                            Sparkline(values: monitor.history.coreSeries(i, seconds: range.rawValue), color: tint, fixedMax: 1, lineWidth: 1.5, fill: true)
                        }
                        .padding(.top, 4)
                        .frame(height: 56)
                        .background(PaperWell())
                        .clipShape(RoundedRectangle(cornerRadius: Paper.wellRadius))
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(
                        "\(core.kind == .efficiency ? "Efficiency core" : core.kind == .performance ? "Performance core" : "Core") \(names[i]): \(Format.percent(core.load)) now")
                }
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
        .paperSheet(Theme.sheet)
    }
}

/// Details (or a list of rows): a title, rows between dashed rules; a row with a history ends in
/// › and opens it in a well under the rows, with the hover mark (local time).
struct DetailRows<Extra: View>: View {
    var title: String
    var caption: String?
    var rows: [PanelRow]
    var range: AppSettings.GraphRange
    @ViewBuilder var extra: Extra
    @State private var open: HistoryItem?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(Theme.display(18))
                Spacer(minLength: 8)
                if let caption { Text(caption).font(.system(size: 12)).foregroundStyle(Theme.muted) }
            }
            .padding(.bottom, 6)
            ForEach(rows) { row in
                rowView(row)
                DashedRule()
            }
            extra
            if let open, rows.contains(where: { $0.history == open }) {
                InlineHistory(item: open, range: range).padding(.top, 12)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperSheet(Theme.sheet)
    }

    @ViewBuilder private func rowView(_ row: PanelRow) -> some View {
        let lit = row.history != nil && row.history == open
        // A key and value too wide for one line (a narrow column) put the value under the key,
        // never an elided key ("Load…erage").
        let line = ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                if let dot = row.dot {
                    Group {
                        if row.outlined { RoundedRectangle(cornerRadius: 2).strokeBorder(Theme.muted, lineWidth: 1) } else { RoundedRectangle(cornerRadius: 2).fill(dot) }
                    }
                    .frame(width: 9, height: 9)
                }
                Text(row.key).lineLimit(1).fixedSize().padding(.leading, row.indented ? 12 : 0)
                if let hint = row.hint {
                    ViewThatFits(in: .horizontal) {
                        Text(hint).font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize()
                        Color.clear.frame(width: 0, height: 0)
                    }
                    .layoutPriority(-1)
                }
                Spacer(minLength: 8)
                Text(row.value + (row.history != nil ? " ›" : "")).font(Theme.number(14, weight: .semibold)).foregroundStyle(row.valueColor).lineLimit(1)
                    .layoutPriority(1)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(row.key).lineLimit(1).truncationMode(.middle).padding(.leading, row.indented ? 12 : 0)
                // The value whole, under its key, on up to two lines.
                Text(row.value + (row.history != nil ? " ›" : "")).font(Theme.number(14, weight: .semibold)).foregroundStyle(row.valueColor)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .trailing).multilineTextAlignment(.trailing)
            }
            .padding(.vertical, 4)
        }
        .font(.system(size: 14))
        .padding(.horizontal, 8).frame(minHeight: 36)
        .background(lit ? Theme.stock : Color.clear, in: RoundedRectangle(cornerRadius: Paper.radius))
        if let item = row.history {
            Button {
                open = open == item ? nil : item
            } label: {
                line.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(lit ? .isSelected : [])
            .accessibilityHint("Shows its history")
        } else {
            line.accessibilityElement(children: .combine)
        }
    }
}

/// A row's history under Details: its title and range in small caps, the area with the hover mark.
struct InlineHistory: View {
    var item: HistoryItem
    var range: AppSettings.GraphRange
    @Environment(Monitor.self) private var monitor
    @Environment(AppSettings.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hover: Double?

    var body: some View {
        let values = monitor.history.series(item.source, seconds: range.rawValue, points: HistoryView.points(range))
        let top = item.unit == .percent ? 1 : max(values.max() ?? 0, 0.0001) * 1.1
        let coverage = TimeAxis.coverage(recorded: monitor.history.seconds(item.source), range: range.rawValue)
        VStack(alignment: .leading, spacing: 6) {
            Text("\(item.title) · last \(range.label)".uppercased()).font(.system(size: 11, weight: .semibold)).tracking(11 * Paper.labelTracking)
                .foregroundStyle(Theme.muted).lineLimit(1)
            Group {
                if values.count > 1 {
                    GeometryReader { geo in
                        let w = geo.size.width, h = geo.size.height
                        ZStack(alignment: .topLeading) {
                            TimeCovered(fraction: coverage) { Sparkline(values: values, color: item.color, fixedMax: top, lineWidth: 1.5, fill: true) }
                            if let i = hover.flatMap({ HistoryView.index(at: $0, count: values.count, coverage: coverage) }) {
                                let n = values.count
                                let x = w * (1 - coverage) + (n > 1 ? w * coverage * CGFloat(i) / CGFloat(n - 1) : w)
                                let y = h - h * CGFloat(min(1, max(0, values[i] / top)))
                                let ago = HistoryView.secondsAgo(index: i, count: n, span: coverage * Double(range.rawValue))
                                ChartHoverMark(
                                    point: CGPoint(x: x, y: y), size: geo.size, color: item.color,
                                    stamp: ChartStamp.text(Date().addingTimeInterval(-ago), now: Date()), value: HistoryView.text(values[i], item.unit, settings)
                                )
                                .transition(Motion.tipIn)
                            }
                        }
                        .animation(Motion.on(Motion.tip, reduce: reduceMotion), value: hover == nil)
                        .contentShape(Rectangle())
                        .onContinuousHover(coordinateSpace: .local) { phase in
                            switch phase {
                            case .active(let p): hover = w > 0 ? Double(p.x / w) : nil
                            case .ended: hover = nil
                            }
                        }
                    }
                } else {
                    Text("Collecting…").font(.system(size: 12)).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(height: 60)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(PaperWell(radius: Paper.radius))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.title), last \(range.label)")
    }
}
