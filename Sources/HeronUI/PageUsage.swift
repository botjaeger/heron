import HeronCore
import SwiftUI

// A hardware page's content (Apple HIG boards): one chart over the readings it can draw; under it
// the cores, bars and lists, each a card under its heading. A click on a reading, a core or a row
// with a history puts it in the chart; another click on a core or a row goes back.

struct PageUsage: View {
    var model: DetailPageModel
    var snapshot: Snapshot
    /// The page's content width.
    var width: CGFloat
    @Binding var selection: PageSelection?

    var body: some View {
        if let focus = model.focus(selection, snapshot) {
            VStack(spacing: 0) {
                PageChart(focus: focus, color: model.color)
                DashedRule()
                ReadingStrip(model: model, picked: pickedReading, pick: { selection = .reading($0) })
            }
            .clipShape(RoundedRectangle(cornerRadius: PageMetrics.cardRadius))
            .paperSheet(Theme.settingsCard, radius: PageMetrics.cardRadius)
            .frame(minHeight: 340, maxHeight: .infinity)
        }
        if !model.charts.isEmpty || !model.blocks.isEmpty {
            GroupColumns(columns: width >= PageMetrics.sideBySide ? 2 : 1, spacing: PageMetrics.gap) {
                ForEach(model.charts) { ReadingCard(reading: $0, focus: model.focus(on: $0), color: model.color) }
                ForEach(model.blocks) { BlockGroup(block: $0, model: model, snapshot: snapshot, selection: $selection) }
            }
            .fixedSize(horizontal: false, vertical: true)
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
}

/// Groups in equal columns, each put under the shortest column so far, in order.
struct GroupColumns: Layout {
    var columns: Int
    var spacing: CGFloat

    /// Each group's column and top, for its height, and the height of them all.
    static func places(_ heights: [CGFloat], columns: Int, spacing: CGFloat) -> (places: [(column: Int, y: CGFloat)], height: CGFloat) {
        var ends = [CGFloat](repeating: 0, count: max(1, columns))
        let places = heights.map { height in
            let column = ends.indices.min { ends[$0] < ends[$1] } ?? 0
            let y = ends[column]
            ends[column] += height + spacing
            return (column, y)
        }
        return (places, max(0, (ends.max() ?? 0) - spacing))
    }

    private func column(_ width: CGFloat) -> CGFloat { max(0, (width - spacing * CGFloat(columns - 1)) / CGFloat(columns)) }

    private func heights(_ subviews: Subviews, width: CGFloat) -> [CGFloat] {
        subviews.map { $0.sizeThatFits(ProposedViewSize(width: column(width), height: nil)).height }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 640, height: 0)).width
        return CGSize(width: width, height: Self.places(heights(subviews, width: width), columns: columns, spacing: spacing).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = column(bounds.width)
        let places = Self.places(heights(subviews, width: bounds.width), columns: columns, spacing: spacing).places
        for (view, place) in zip(subviews, places) {
            view.place(
                at: CGPoint(x: bounds.minX + CGFloat(place.column) * (width + spacing), y: bounds.minY + place.y), anchor: .topLeading,
                proposal: ProposedViewSize(width: width, height: nil))
        }
    }
}

// MARK: - The chart

/// What a page's chart draws, from the histories Heron keeps.
@MainActor
enum PageSeries {
    /// A line's values over the range: a core's, one history, or the average of several.
    static func values(_ line: DetailPageModel.Focus.Line, _ range: AppSettings.GraphRange, _ monitor: Monitor) -> [Double] {
        let points = HistoryView.points(range)
        if let core = line.core { return monitor.history.coreSeries(core, seconds: range.rawValue, points: points) }
        return average(line.sources.map { monitor.history.series($0, seconds: range.rawValue, points: points) }).map { $0 * line.factor }
    }

    /// Several histories as one, aligned on their newest values.
    nonisolated static func average(_ all: [[Double]]) -> [Double] {
        guard let first = all.first else { return [] }
        guard all.count > 1 else { return first }
        let n = all.map(\.count).min() ?? 0
        let tails = all.map { Array($0.suffix(n)) }
        return (0..<n).map { i in tails.map { $0[i] }.reduce(0, +) / Double(tails.count) }
    }

    static func coverage(_ line: DetailPageModel.Focus.Line, _ range: AppSettings.GraphRange, _ monitor: Monitor) -> Double {
        let recorded = line.core == nil ? line.sources.first.map { monitor.history.seconds($0) } ?? 0 : monitor.history.coreSeconds
        return TimeAxis.coverage(recorded: recorded, range: range.rawValue)
    }
}

/// The plot of a reading, a core or a row, with the reading drawn beside it.
private struct FocusPlot: View {
    var focus: DetailPageModel.Focus
    var color: Color
    var room: CGFloat
    @Environment(Monitor.self) private var monitor
    @Environment(AppSettings.self) private var settings
    @State private var hover: Double?

    var body: some View {
        let range = settings.graphRange
        let lines = [focus.lead, focus.second].compactMap { $0 }.enumerated().map { i, line in
            TimePlot.Line(name: line.name, values: PageSeries.values(line, range, monitor), color: i == 0 ? color : color.opacity(0.6), dashed: i > 0, fill: i == 0)
        }
        TimePlot(
            lines: lines, top: max(focus.top ?? TimePlot.scale(lines.flatMap(\.values).max() ?? 0, unit: focus.unit), 0.0001), unit: focus.unit,
            coverage: PageSeries.coverage(focus.lead, range, monitor), range: range, room: room, hover: $hover
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(focus.lead.name), last \(range.name)")
        .accessibilityValue(focus.lead.value)
    }
}

/// The page's chart: the value now and what it is, then the plot filling the room left.
struct PageChart: View {
    var focus: DetailPageModel.Focus
    var color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 11) {
                Text(focus.lead.value).font(Theme.display(36)).foregroundStyle(focus.alert ?? color).lineLimit(1).fixedSize()
                // "All Cores. User 22%, system 12%".
                Text([focus.lead.name, focus.note].compactMap { $0 }.joined(separator: ". ")).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                if let second = focus.second {
                    HStack(spacing: 6) {
                        Path { p in
                            p.move(to: CGPoint(x: 0, y: 2)); p.addLine(to: CGPoint(x: 18, y: 2))
                        }
                        .stroke(color.opacity(0.7), style: TimePlot.dash).frame(width: 18, height: 4)
                        Text("\(second.name) \(second.value)").lineLimit(1)
                    }
                    .fixedSize()
                }
            }
            .font(.system(size: 13)).foregroundStyle(Theme.muted).monospacedDigit()
            FocusPlot(focus: focus, color: color, room: 56).frame(minHeight: 120, maxHeight: .infinity).padding(.top, 12)
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 8)
        .accessibilityElement(children: .contain)
    }
}

/// A reading with a chart of its own: its name, its value and note, and a small plot.
struct ReadingCard: View {
    var reading: DetailPageModel.Reading
    var focus: DetailPageModel.Focus
    var color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(reading.key).font(.system(size: 13, weight: .semibold))
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Text(reading.value).font(Theme.display(22)).foregroundStyle(reading.alert ?? .primary).lineLimit(1).fixedSize()
                if let note = reading.note { Text(note).font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1) }
            }
            .padding(.top, 4)
            FocusPlot(focus: focus, color: color, room: 40).frame(height: 128).padding(.top, 12)
        }
        .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperSheet(Theme.settingsCard, radius: PageMetrics.cardRadius)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - The readings

/// The readings under the chart in equal cells, the drawn one marked.
struct ReadingStrip: View {
    var model: DetailPageModel
    var picked: String?
    var pick: (String) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(model.readings) { cell($0, first: $0.key == model.readings.first?.key) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Readings, pick one to draw it")
    }

    private func cell(_ reading: DetailPageModel.Reading, first: Bool) -> some View {
        let on = picked == reading.key
        return Button {
            pick(reading.key)
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(reading.key).font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.8)
                Text(reading.value).font(Theme.display(17)).foregroundStyle(reading.alert ?? (on ? model.color : .primary)).lineLimit(1).minimumScaleFactor(0.6)
                Text(reading.note ?? " ").font(.system(size: 11)).foregroundStyle(Theme.muted).monospacedDigit()
                    // Two lines in the smallest window, never cut short.
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 14).padding(.top, 13).padding(.bottom, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background { if on { Theme.settingsSelection } }
            .overlay(alignment: .top) { if on { model.color.frame(height: 3) } }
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

// MARK: - Groups

/// A list under the chart in its card: the cores, or rows; every row behind a button at its foot.
private struct BlockGroup: View {
    var block: DetailPageModel.Block
    var model: DetailPageModel
    var snapshot: Snapshot
    @Binding var selection: PageSelection?
    @State private var expanded = false

    var body: some View {
        PageGroup(block.title, note: block.caption) {
            if block.content == .cores {
                CoreBars(cores: snapshot.cpu?.cores ?? [], color: model.color, selection: $selection)
            } else {
                let rows = expanded && !block.all.isEmpty ? block.all : block.rows
                ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                    PageRow(row: row, bar: block.content == .bars, color: model.color, first: i == 0, selection: $selection)
                }
                if !block.all.isEmpty {
                    Button {
                        expanded.toggle()
                    } label: {
                        Text(expanded ? "Show Fewer" : block.allTitle).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.navyText)
                            .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading).padding(.horizontal, 14).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .overlay(alignment: .top) { DashedRule() }
                }
            }
        }
    }
}

/// Every core's load as a bar; a click draws the core's history.
struct CoreBars: View {
    var cores: [CoreLoad]
    var color: Color
    @Binding var selection: PageSelection?

    /// More cores than this go in two rows, or their names would not fit.
    static let oneRow = 16

    var body: some View {
        let names = DetailPageModel.coreNames(cores)
        let half = cores.count > Self.oneRow ? (cores.count + 1) / 2 : cores.count
        VStack(spacing: 10) {
            ForEach(Array(stride(from: 0, to: cores.count, by: max(1, half))), id: \.self) { start in
                HStack(spacing: 6) {
                    ForEach(start..<min(start + half, cores.count), id: \.self) { bar($0, name: names[$0]) }
                    // A shorter second row keeps the first one's bar width.
                    ForEach(0..<max(0, start + half - cores.count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                }
            }
        }
        .frame(height: cores.count > Self.oneRow ? 220 : 152)
        .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 10)
    }

    private func bar(_ i: Int, name: String) -> some View {
        let load = cores[i].load.unitClamped, on = selection == .core(i), kind = cores[i].kind
        // "Core 3" is too wide under a bar: the number alone.
        let short = kind == .unknown ? "\(i + 1)" : name
        return Button {
            selection = on ? nil : .core(i)
        } label: {
            VStack(spacing: 6) {
                GeometryReader { geo in
                    ZStack(alignment: .bottom) {
                        PaperWell(radius: 4, fill: Theme.track)
                        color.frame(height: geo.size.height * load)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay { if on { RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.navyText, lineWidth: 2) } }
                Text(short).font(.system(size: 11, weight: on ? .bold : .regular)).foregroundStyle(on ? Color.primary : Theme.muted).monospacedDigit().lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(name): \(Format.percent(load))")
        .accessibilityLabel(kind == .efficiency ? "Efficiency core \(name)" : kind == .performance ? "Performance core \(name)" : name)
        .accessibilityValue(Format.percent(load))
        .accessibilityHint("Shows its history")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - Rows

/// A row of a list under the chart: its name, hint and value, over its bar in a list of bars. One
/// with a history puts it in the chart.
private struct PageRow: View {
    var row: DetailPageModel.Row
    var bar: Bool
    var color: Color
    var first: Bool
    @Binding var selection: PageSelection?
    @Environment(AppServices.self) private var services
    @State private var hovered = false

    var body: some View {
        if let item = row.row.history {
            let on = selection == .row(item)
            Button {
                selection = on ? nil : .row(item)
            } label: {
                content(on: on).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovered = $0 }
            .help("Show its history in the chart")
            .accessibilityHint("Shows its history")
            .accessibilityAddTraits(on ? .isSelected : [])
        } else {
            content(on: false).accessibilityElement(children: row.action == nil ? .combine : .contain)
        }
    }

    private func content(on: Bool) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                Text(row.row.key).lineLimit(1).truncationMode(.middle).padding(.leading, row.row.indented ? 12 : 0).help(row.row.key)
                if let hint = row.row.hint {
                    // Left out where it does not fit, never the name cut for it.
                    ViewThatFits(in: .horizontal) {
                        Text(hint).font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1).fixedSize()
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
                Meter(fraction: fraction, color: row.row.valueColor == .primary ? color : row.row.valueColor, height: 4)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .frame(minHeight: 38)
        .background { if on || hovered { Theme.settingsSelection.opacity(on ? 1 : 0.5) } }
        .overlay(alignment: .top) { if !first { DashedRule() } }
    }

    @ViewBuilder private var trailing: some View {
        switch row.action {
        case .publicIP:
            if let ip = services.publicIP { value(ip) } else { link("Look Up") { services.fetchPublicIP() } }
        case .batterySettings:
            HStack(spacing: 10) {
                if !row.row.value.isEmpty { value(row.row.value) }
                link("Open Battery Settings…") { services.openURL(AppServices.batterySettings) }
                    .help("macOS sets the limit, in System Settings › Battery › Charging")
            }
        case nil: value(row.row.value)
        }
    }

    private func link(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.navyText).contentShape(Rectangle())
        }
        .buttonStyle(.plain).fixedSize()
    }

    /// Muted, unless a warning colours it.
    private func value(_ text: String) -> some View {
        Text(text).monospacedDigit().foregroundStyle(row.row.valueColor == .primary ? Theme.muted : row.row.valueColor).lineLimit(1).minimumScaleFactor(0.75)
    }
}
