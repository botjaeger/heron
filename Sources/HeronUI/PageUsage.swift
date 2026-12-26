import HeronCore
import SwiftUI

// A hardware page's Usage side ("Hardware pages" boards): one chart over the readings it can draw;
// under it the cores, bars and lists. A click on a reading, a core or a row with a history puts it
// in the chart; another click on a core or a row goes back.

struct PageUsage: View {
    var model: DetailPageModel
    var snapshot: Snapshot
    /// The page's content width.
    var width: CGFloat
    @Binding var selection: PageSelection?
    @Environment(AppSettings.self) private var settings

    /// The lists go side by side from this width.
    private static let sideBySide: CGFloat = 760

    var body: some View {
        if let focus = model.focus(selection, snapshot) {
            VStack(spacing: 0) {
                PageChart(focus: focus, color: model.color, range: settings.graphRange) { settings.graphRange = $0 }
                DashedRule()
                ReadingStrip(model: model, width: width, picked: pickedReading, pick: { selection = .reading($0) })
            }
            .paperSheet(Theme.sheet)
            .frame(minHeight: 340, maxHeight: .infinity)
        }
        if !model.blocks.isEmpty {
            if width >= Self.sideBySide {
                WeightedColumns(weights: model.blocks.map(\.weight), spacing: 14) { blocks }.fixedSize(horizontal: false, vertical: true)
            } else {
                blocks
            }
        }
    }

    /// The reading the chart draws; none while it draws a core or a row.
    private var pickedReading: String? {
        switch selection {
        case .reading(let key) where model.readings.contains { $0.key == key }: return key
        case .core(let i) where model.focus(.core(i), snapshot)?.lead.core == i: return nil
        case .row(let item) where model.blocks.contains { $0.rows.contains { $0.row.history == item } }: return nil
        default: return model.readings.first?.key
        }
    }

    private var blocks: some View {
        ForEach(model.blocks) { block in
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(block.title).font(Theme.display(16)).lineLimit(1).fixedSize()
                    Spacer(minLength: 0)
                    if let caption = block.caption { Text(caption).font(.system(size: 12)).foregroundStyle(Theme.muted).monospacedDigit().lineLimit(1) }
                }
                .padding(.bottom, 6)
                switch block.content {
                case .cores: CoreBars(cores: snapshot.cpu?.cores ?? [], clocks: snapshot.clocks, color: model.color, selection: $selection)
                case .split:
                    // Free is the bar's own ground, as its outlined swatch says.
                    SplitMeter(parts: block.rows.filter { !$0.row.outlined }.map { ($0.fraction ?? 0, $0.row.dot ?? Theme.muted) }, height: 14).padding(.bottom, 4)
                    rows(block)
                case .bars, .rows: rows(block)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .paperSheet(Theme.sheet)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(block.title)
        }
    }

    private func rows(_ block: DetailPageModel.Block) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(block.rows.enumerated()), id: \.offset) { i, row in
                PageRow(row: row, bar: block.content == .bars, color: model.color, first: i == 0, selection: $selection)
            }
        }
    }
}

/// Columns from the top, the width shared by weight, each as tall as the tallest.
struct WeightedColumns: Layout {
    var weights: [CGFloat]
    var spacing: CGFloat

    static func widths(_ width: CGFloat, weights: [CGFloat], spacing: CGFloat) -> [CGFloat] {
        let room = max(0, width - spacing * CGFloat(max(0, weights.count - 1))), all = max(weights.reduce(0, +), 0.0001)
        return weights.map { room * $0 / all }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 640, height: 0)).width
        let heights = zip(subviews, Self.widths(width, weights: weights, spacing: spacing)).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }
        return CGSize(width: width, height: max(heights.max() ?? 0, proposal.height.map { $0.isFinite ? $0 : 0 } ?? 0))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (view, width) in zip(subviews, Self.widths(bounds.width, weights: weights, spacing: spacing)) {
            view.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading, proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + spacing
        }
    }
}

// MARK: - The chart

/// The chart: what it draws and its value now, the range at the right, the area filling the room
/// left with its scale, its time labels and the hover mark (local time).
struct PageChart: View {
    var focus: DetailPageModel.Focus
    var color: Color
    var range: AppSettings.GraphRange
    var choose: (AppSettings.GraphRange) -> Void
    @Environment(Monitor.self) private var monitor
    @Environment(AppSettings.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hover: Double?

    /// The faint second line, and its key beside the number.
    private static let dash = StrokeStyle(lineWidth: 1.5, dash: [4, 3])

    var body: some View {
        let lines = [focus.lead, focus.second].compactMap { $0 }
        let values = lines.map(series)
        let top = max(focus.top ?? (values.flatMap { $0 }.max() ?? 0) * 1.1, 0.0001)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 0) {
                    SettingsCaption("\(focus.lead.name) · last \(range.label)").lineLimit(1)
                    // The notes go under the number when they do not fit beside it.
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            number; notes
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            number; notes
                        }
                    }
                }
                Spacer(minLength: 0)
                RangePicker(selection: range, choose: choose).fixedSize()
            }
            .padding(.leading, 20).padding(.trailing, 18).padding(.top, 16)
            chart(lines: lines, values: values, top: top).frame(minHeight: 120, maxHeight: .infinity).padding(.top, 8)
            AxisLabels(labels: [HistoryView.ago(range), "now"]).padding(.horizontal, 20).padding(.top, 5).padding(.bottom, 7)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(focus.lead.name), last \(range.label)")
    }

    private var number: some View {
        Text(focus.lead.value).font(Theme.display(44)).foregroundStyle(focus.alert ?? color).lineLimit(1).fixedSize()
    }

    private var notes: some View {
        HStack(spacing: 12) {
            if let note = focus.note { Text(note).lineLimit(1) }
            if let second = focus.second {
                HStack(spacing: 6) {
                    Path { p in
                        p.move(to: CGPoint(x: 0, y: 2)); p.addLine(to: CGPoint(x: 18, y: 2))
                    }
                    .stroke(color.opacity(0.7), style: Self.dash).frame(width: 18, height: 4)
                    Text("\(second.name) \(second.value)").lineLimit(1)
                }
            }
        }
        .font(.system(size: 13)).foregroundStyle(Theme.muted).monospacedDigit().fixedSize()
    }

    /// A line's values over the range: a core's, one history, or the average of several.
    private func series(_ line: DetailPageModel.Focus.Line) -> [Double] {
        let points = HistoryView.points(range)
        if let core = line.core { return monitor.history.coreSeries(core, seconds: range.rawValue, points: points) }
        return Self.average(line.sources.map { monitor.history.series($0, seconds: range.rawValue, points: points) }).map { $0 * line.factor }
    }

    /// Several histories as one, aligned on their newest values.
    static func average(_ all: [[Double]]) -> [Double] {
        guard let first = all.first else { return [] }
        guard all.count > 1 else { return first }
        let n = all.map(\.count).min() ?? 0
        let tails = all.map { Array($0.suffix(n)) }
        return (0..<n).map { i in tails.map { $0[i] }.reduce(0, +) / Double(tails.count) }
    }

    @ViewBuilder private func chart(lines: [DetailPageModel.Focus.Line], values: [[Double]], top: Double) -> some View {
        let lead = values.first ?? []
        if lead.count > 1 {
            let recorded = focus.lead.core == nil ? focus.lead.sources.first.map { monitor.history.seconds($0) } ?? 0 : monitor.history.coreSeconds
            let coverage = TimeAxis.coverage(recorded: recorded, range: range.rawValue)
            GeometryReader { geo in
                let w = geo.size.width, h = geo.size.height
                ZStack(alignment: .topLeading) {
                    ChartGuides(top: true)
                    TimeCovered(fraction: coverage) {
                        ZStack {
                            if values.count > 1 { DashedLine(values: values[1], top: top).stroke(color.opacity(0.6), style: Self.dash) }
                            Sparkline(values: lead, color: color, fixedMax: top, lineWidth: 2, fill: true)
                        }
                    }
                    Text(HistoryView.text(top, focus.unit, settings)).padding(.leading, 20).offset(y: 3)
                    Text(HistoryView.text(top / 2, focus.unit, settings)).padding(.leading, 20).offset(y: h / 2 + 3)
                    if let i = hover.flatMap({ HistoryView.index(at: $0, count: lead.count, coverage: coverage) }) {
                        let n = lead.count
                        let x = w * (1 - coverage) + (n > 1 ? w * coverage * CGFloat(i) / CGFloat(n - 1) : w)
                        let ago = HistoryView.secondsAgo(index: i, count: n, span: coverage * Double(range.rawValue))
                        // A dot on every line, and a row per line in the readout.
                        let dots = values.indices.compactMap { k -> (point: CGPoint, color: Color)? in
                            guard values[k].indices.contains(i) else { return nil }
                            return (CGPoint(x: x, y: h - h * CGFloat(min(1, max(0, values[k][i] / top)))), k == 0 ? color : color.opacity(0.6))
                        }
                        let readout = zip(lines, values).compactMap { line, v in
                            v.indices.contains(i) ? (values.count > 1 ? "\(line.name) " : "") + HistoryView.text(v[i], focus.unit, settings) : nil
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
        } else {
            Text("Collecting…").font(.system(size: 12)).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// The faint second line of a chart.
private struct DashedLine: Shape {
    var values: [Double]
    var top: Double
    func path(in rect: CGRect) -> Path {
        Path { p in
            guard values.count > 1 else { return }
            p.addLines(
                values.enumerated().map { i, v in
                    CGPoint(x: rect.width * CGFloat(i) / CGFloat(values.count - 1), y: rect.height * (1 - CGFloat(min(1, max(0, v / top)))))
                })
        }
    }
}

// MARK: - The readings

/// The readings under the chart in equal cells, the drawn one marked; two rows when one is too narrow.
struct ReadingStrip: View {
    var model: DetailPageModel
    var width: CGFloat
    var picked: String?
    var pick: (String) -> Void

    /// A cell holds "3,263 rpm" and "4 cores · 1.5 GHz" from this width.
    static let cell: CGFloat = 128

    /// How many readings go in a row: all, or half (rounded up).
    static func perRow(_ count: Int, width: CGFloat) -> Int { CGFloat(count) * cell <= width ? count : max(1, (count + 1) / 2) }

    var body: some View {
        let per = Self.perRow(model.readings.count, width: width)
        VStack(spacing: 0) {
            ForEach(Array(stride(from: 0, to: model.readings.count, by: max(1, per))), id: \.self) { start in
                if start > 0 { DashedRule() }
                HStack(spacing: 0) {
                    ForEach(model.readings[start..<min(start + per, model.readings.count)]) { cell($0, first: $0.key == model.readings[start].key) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Readings, pick one to draw it")
    }

    private func cell(_ reading: DetailPageModel.Reading, first: Bool) -> some View {
        let on = picked == reading.key
        return Button {
            pick(reading.key)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(reading.key).font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
                Text(reading.value).font(Theme.display(20)).foregroundStyle(reading.alert ?? (on ? model.color : .primary)).lineLimit(1).minimumScaleFactor(0.6)
                Text(reading.note ?? " ").font(.system(size: 11)).foregroundStyle(Theme.muted).monospacedDigit()
                    // Two lines in the smallest window, never cut short.
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 11)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background { if on { Theme.stock } }
            .overlay(alignment: .top) { if on { model.color.frame(height: 2) } }
            .overlay(alignment: .leading) { if !first { DashedRule(vertical: true) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(reading.note ?? "")
        .accessibilityLabel(reading.key).accessibilityValue([reading.value, reading.note].compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint("Shows its history")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - Cores

/// Every core's load as a bar in its kind's group; a click draws the core's history.
struct CoreBars: View {
    var cores: [CoreLoad]
    var clocks: ClockReading?
    var color: Color
    @Binding var selection: PageSelection?

    /// More cores than this and the groups go one over the other, or the names would not fit.
    private static let oneRow = 16

    var body: some View {
        let groups = DetailPageModel.coreGroups(cores), names = DetailPageModel.coreNames(cores)
        if cores.count <= Self.oneRow {
            // By the bars, but a group of two still has the room of its name and load.
            WeightedColumns(weights: groups.map { CGFloat(max($0.places.count, 4)) }, spacing: 20) {
                ForEach(groups, id: \.title) { group($0, names) }
            }
        } else {
            VStack(spacing: 12) { ForEach(groups, id: \.title) { group($0, names) } }
        }
    }

    private func group(_ group: (kind: CoreLoad.Kind, title: String, places: [Int]), _ names: [String]) -> some View {
        let mhz = group.kind == .efficiency ? clocks?.efficiencyMHz : group.kind == .performance ? clocks?.performanceMHz : nil
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(group.title).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Text(Format.percent(cores.averageLoad(of: group.kind) ?? 0)).font(Theme.number(13, weight: .bold)).fixedSize()
            }
            .font(.system(size: 13, weight: .semibold))
            Text("\(group.places.count) cores" + (mhz.map { " · \(Format.gigahertz($0))" } ?? "")).font(.system(size: 12)).foregroundStyle(Theme.muted)
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            HStack(spacing: cores.count > Self.oneRow ? 4 : 6) {
                ForEach(group.places, id: \.self) { bar($0, name: names[$0], kind: group.kind) }
            }
            .padding(.top, 8)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func bar(_ i: Int, name: String, kind: CoreLoad.Kind) -> some View {
        let load = cores[i].load.unitClamped, on = selection == .core(i)
        // "Core 3" is too wide under a bar: the number alone.
        let short = kind == .unknown ? "\(i + 1)" : name
        return Button {
            selection = on ? nil : .core(i)
        } label: {
            VStack(spacing: 5) {
                GeometryReader { geo in
                    ZStack(alignment: .bottom) {
                        PaperWell(radius: 3)
                        color.frame(height: geo.size.height * load)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .overlay { if on { RoundedRectangle(cornerRadius: 3).strokeBorder(Theme.navyText, lineWidth: 2) } }
                .frame(minHeight: 84, maxHeight: .infinity)
                Text(short).font(.system(size: 10.5, weight: on ? .bold : .regular)).foregroundStyle(on ? Color.primary : Theme.muted).monospacedDigit().lineLimit(1).fixedSize()
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(name) · \(Format.percent(load))")
        .accessibilityLabel(kind == .efficiency ? "Efficiency core \(name)" : kind == .performance ? "Performance core \(name)" : name)
        .accessibilityValue(Format.percent(load))
        .accessibilityHint("Shows its history")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - Rows

/// A row of a list under the chart: its name, hint and value, over its bar in a list of bars. One
/// with a history ends in › and puts it in the chart.
private struct PageRow: View {
    var row: DetailPageModel.Row
    var bar: Bool
    var color: Color
    var first: Bool
    @Binding var selection: PageSelection?
    @Environment(AppServices.self) private var services

    var body: some View {
        if let item = row.row.history {
            let on = selection == .row(item)
            Button {
                selection = on ? nil : .row(item)
            } label: {
                content(on: on).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows its history")
            .accessibilityAddTraits(on ? .isSelected : [])
        } else {
            content(on: false).accessibilityElement(children: row.action == nil ? .combine : .contain)
        }
    }

    private func content(on: Bool) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                if let process = row.process { ProcessIcon(pid: process.pid, name: process.name, size: 16) }
                if let fan = row.fan { StateFan(turn: Motion.fanTurn(rpm: fan.rpm, maxRPM: fan.maxRPM), size: 16).foregroundStyle(Theme.fan) }
                if let dot = row.row.dot {
                    RoundedRectangle(cornerRadius: 2).fill(row.row.outlined ? Color.clear : dot)
                        .overlay { if row.row.outlined { RoundedRectangle(cornerRadius: 2).strokeBorder(Theme.muted, lineWidth: 1) } }
                        .frame(width: 9, height: 9)
                }
                Text(row.row.key).lineLimit(1).truncationMode(.middle).padding(.leading, row.row.indented ? 12 : 0).help(row.row.key)
                if let hint = row.row.hint {
                    // Left out where it does not fit, never the name cut for it.
                    ViewThatFits(in: .horizontal) {
                        Text(hint).font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1).fixedSize()
                        Color.clear.frame(width: 0, height: 0)
                    }
                    .layoutPriority(-1)
                }
                Spacer(minLength: 8)
                trailing.layoutPriority(1)
            }
            .font(.system(size: 13))
            // Its own height: sharing the row's with the bar, a value that may shrink did.
            .fixedSize(horizontal: false, vertical: true)
            if bar, let fraction = row.fraction {
                Meter(fraction: fraction, color: row.row.valueColor == .primary ? color.opacity(0.75) : row.row.valueColor, height: 4)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, bar ? 6 : 4)
        .frame(minHeight: bar ? 38 : 34)
        .background { if on { RoundedRectangle(cornerRadius: Paper.radius).fill(Theme.stock) } }
        .overlay(alignment: .top) { if !first, !bar { DashedRule() } }
        .padding(.horizontal, -8)
    }

    @ViewBuilder private var trailing: some View {
        switch row.action {
        case .publicIP:
            if let ip = services.publicIP {
                value(ip)
            } else {
                Button("Look up") { services.fetchPublicIP() }.buttonStyle(.link).font(.system(size: 13, weight: .semibold))
            }
        case .batterySettings:
            HStack(spacing: 10) {
                if !row.row.value.isEmpty { value(row.row.value) }
                Button("Open Battery Settings…") { services.openURL(AppServices.batterySettings) }.buttonStyle(PaperButtonStyle(compact: true)).fixedSize()
                    .help("macOS sets the limit, in System Settings › Battery › Charging")
            }
        case nil: value(row.row.value + (row.row.history != nil ? " ›" : ""))
        }
    }

    private func value(_ text: String) -> some View {
        Text(text).font(Theme.number(13, weight: .semibold)).foregroundStyle(row.row.valueColor).lineLimit(1).minimumScaleFactor(0.75)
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
