import HeronCore
import SwiftUI

/// What every history row, link and button shares, like a menu item with a submenu: resting the
/// pointer on it opens its history beside the panel (`DetailPanels.pointerOnHistoryRow`), a click
/// opens it at once, and it reports its frame so the history lines up with it.
private struct HistoryHover: ViewModifier {
    var item: HistoryItem
    var panels: DetailPanels
    @Binding var hovered: Bool

    func body(content: Content) -> some View {
        content
            .onHover { inside in
                hovered = inside
                panels.pointerOnHistoryRow(item, inside: inside)
            }
            .background {
                GeometryReader { geo in
                    // The panel's own space, never `.global` (see `CardFrameSpaceTests`).
                    let frame = geo.frame(in: .named(DetailPanels.space))
                    Color.clear
                        .onAppear { panels.reportHistoryFrame(item, frame) }
                        .onChange(of: frame) { _, new in panels.reportHistoryFrame(item, new) }
                }
            }
            .accessibilityAddTraits(panels.history == item ? .isSelected : [])
            .accessibilityHint(item.isAIResets ? "Shows each reset, what it refills and when it runs out" : "Shows its history")
    }
}

/// A panel row Heron keeps a history of: the row, then a chart glyph that brightens on hover;
/// resting on it (or clicking) opens that history beside the panel, and the row stays lit while
/// it is open. Without the panels (renders outside the app) the glyph still marks it.
struct HistoryRow<Content: View>: View {
    var item: HistoryItem
    @ViewBuilder var content: Content
    @Environment(DetailPanels.self) private var panels: DetailPanels?
    @State private var hovered = false

    var body: some View {
        let lit = hovered || panels?.history == item
        let row = HStack(spacing: 0) {
            content
            HeronIconView(.chart, size: 12, weight: 2)
                .foregroundStyle(lit ? Color.primary : Theme.muted)
                .frame(width: ChartGlyph.column, alignment: .trailing)
        }
        if let panels {
            Button {
                panels.showHistory(item)
            } label: {
                row.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 6)
            .background(Color.primary.opacity(lit ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 6))
            .padding(.horizontal, -6)
            .modifier(HistoryHover(item: item, panels: panels, hovered: $hovered))
        } else {
            row
        }
    }
}

/// Something that opens a history without a glyph of its own (a big rate figure).
struct HistoryLink<Content: View>: View {
    var item: HistoryItem
    @ViewBuilder var content: Content
    @Environment(DetailPanels.self) private var panels: DetailPanels?
    @State private var hovered = false

    var body: some View {
        if let panels {
            Button {
                panels.showHistory(item)
            } label: {
                content.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(hovered || panels.history == item ? 0.8 : 1)
            .modifier(HistoryHover(item: item, panels: panels, hovered: $hovered))
        } else {
            content
        }
    }
}

/// The small chart button beside a panel card's title: opens the history of its main number.
struct HistoryButton: View {
    var item: HistoryItem
    @Environment(DetailPanels.self) private var panels: DetailPanels?
    @State private var hovered = false

    var body: some View {
        let lit = hovered || panels?.history == item
        let button = Button {
            panels?.showHistory(item)
        } label: {
            HeronIconView(.chart, size: 12, weight: 2)
                .foregroundStyle(lit ? Color.primary : Theme.muted)
                .frame(width: 22, height: 22)
                .background(Color.primary.opacity(lit ? 0.1 : 0.06), in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.title) history")
        if let panels {
            button.modifier(HistoryHover(item: item, panels: panels, hovered: $hovered))
        } else {
            button
        }
    }
}

/// A row's history in its own panel beside the open one (a submenu): `HistoryView` at the
/// prototype's 320 pt.
public struct HistoryPage: View {
    public var item: HistoryItem
    public static let width: CGFloat = 320

    public init(item: HistoryItem) { self.item = item }

    public var body: some View {
        Group {
            if case .aiResets(let account) = item.source {
                AIResetsPage(accountID: account)
            } else {
                HistoryView(item: item)
            }
        }
        .padding(14)
        .frame(width: Self.width)
    }
}

/// A row's history in its panel: the value now, the range with its low and high, an area chart
/// (1 min to 24 h) with gridlines, its scale and two time labels, and the hover mark under the
/// pointer.
struct HistoryView: View {
    var item: HistoryItem
    @Environment(Monitor.self) private var monitor
    @Environment(AppSettings.self) private var settings
    @Environment(DetailPanels.self) private var panels: DetailPanels?

    /// Points drawn per range, as in the design.
    static func points(_ range: AppSettings.GraphRange) -> Int {
        switch range {
        case .oneMinute: return 60
        case .tenMinutes: return 120
        case .oneHour: return 180
        case .oneDay: return 240
        }
    }

    static func ago(_ range: AppSettings.GraphRange) -> String {
        switch range {
        case .oneMinute: return "1 min ago"
        case .tenMinutes: return "10 min ago"
        case .oneHour: return "1 hour ago"
        case .oneDay: return "24 hours ago"
        }
    }

    /// "35 s ago", "4 min ago", "3 h ago".
    static func agoText(_ seconds: Double) -> String { ChartStamp.ago(seconds) }

    static func text(_ value: Double, _ unit: HistoryItem.Unit, _ settings: AppSettings) -> String {
        switch unit {
        case .percent: return Format.percent(value)
        case .watts: return Format.watts(value)
        case .bytes: return Format.bytes(UInt64(max(0, value)))
        case .rate: return Format.rate(value)
        case .networkRate: return Format.rate(value, bits: settings.networkInBits)
        case .temperature: return Format.temperature(value, unit: settings.temperatureUnit)
        case .rpm: return Format.rpm(value)
        case .number: return String(format: "%.2f", value)
        case .count: return String(Int(value.rounded()))
        }
    }

    /// Low, average and high of what the chart shows; nil without values.
    static func stats(_ values: [Double]) -> (low: Double, average: Double, high: Double)? {
        guard let low = values.min(), let high = values.max() else { return nil }
        return (low, values.reduce(0, +) / Double(values.count), high)
    }

    /// The value under the pointer: `fraction` across the chart (0 left, 1 right), with the data
    /// drawn over the right `coverage` of it (`TimeCovered`). Nil left of the data or without any.
    static func index(at fraction: Double, count: Int, coverage: Double) -> Int? {
        guard count > 0, coverage > 0 else { return nil }
        let start = 1 - min(1, coverage)
        guard fraction >= start - 1e-9, fraction <= 1 + 1e-9 else { return nil }
        let t = coverage >= 1 ? fraction : (fraction - start) / min(1, coverage)
        return min(count - 1, max(0, Int((t * Double(count - 1)).rounded())))
    }

    /// How long ago value `index` of `count` was, the values spanning `span` seconds up to now.
    static func secondsAgo(index: Int, count: Int, span: Double) -> Double {
        count > 1 ? Double(count - 1 - index) / Double(count - 1) * span : 0
    }

    var body: some View {
        let range = panels?.historyRange ?? .tenMinutes
        let values = monitor.history.series(item.source, seconds: range.rawValue, points: Self.points(range))
        let top = item.unit == .percent ? 1 : max(values.max() ?? 0, 0.0001) * 1.1
        let coverage = TimeAxis.coverage(recorded: monitor.history.seconds(item.source), range: range.rawValue)
        VStack(alignment: .leading, spacing: 10) {
            Card(spacing: 8) {
                // "Download ……… 4.2 MB/s", then "Last 10 min ……… low 1.1 · high 6.3" (Panels mockup).
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(item.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 8)
                    // No sample yet: no number (never a "–"); the chart says "Collecting…".
                    if let latest = monitor.history.latest(item.source) {
                        Text(Self.text(latest, item.unit, settings)).font(Theme.number(14, weight: .bold)).lineLimit(1)
                    }
                }
                HStack(spacing: 8) {
                    Text("Last \(range.label)")
                    Spacer(minLength: 8)
                    if let stats = Self.stats(values) {
                        Text("low \(Self.text(stats.low, item.unit, settings)) · high \(Self.text(stats.high, item.unit, settings))").lineLimit(1)
                    }
                }
                .font(.system(size: 11)).foregroundStyle(Theme.muted).monospacedDigit()
                RangePicker(selection: range) { panels?.historyRange = $0 }
                Group {
                    if values.count > 1 {
                        chart(values: values, top: top, coverage: coverage, range: range)
                    } else {
                        Text("Collecting…").font(.system(size: 12)).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(height: 110)
                .padding(.top, 14)
                AxisLabels(labels: [Self.ago(range), "Now"])
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("\(item.title) history")
        }
    }

    /// The area chart with its guides and scale, and the readout under the pointer.
    private func chart(values: [Double], top: Double, coverage: Double, range: AppSettings.GraphRange) -> some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let hover = panels?.historyHover.flatMap { Self.index(at: $0, count: values.count, coverage: coverage) }
            ZStack(alignment: .topLeading) {
                ChartGuides(top: true)
                TimeCovered(fraction: coverage) {
                    Sparkline(values: values, color: item.color, fixedMax: top, lineWidth: 1.8, fill: true)
                }
                // The scale sits at the left, as on the Heron window's pages: the newest readings are
                // drawn at the right, where a label would be struck through by the curve.
                Text(Self.text(top, item.unit, settings)).offset(y: -15)
                Text(Self.text(top / 2, item.unit, settings)).offset(y: h / 2 - 15)
                if let i = hover {
                    let n = values.count
                    let x = w * (1 - coverage) + (n > 1 ? w * coverage * CGFloat(i) / CGFloat(n - 1) : w)
                    let y = h - h * CGFloat(min(1, max(0, values[i] / top)))
                    let ago = Self.secondsAgo(index: i, count: n, span: coverage * Double(range.rawValue))
                    ChartHoverMark(
                        point: CGPoint(x: x, y: y), size: geo.size, color: item.color,
                        stamp: ChartStamp.text(Date().addingTimeInterval(-ago), now: Date()),
                        value: Self.text(values[i], item.unit, settings))
                }
            }
            .font(.system(size: 11)).foregroundStyle(Theme.muted).monospacedDigit()
            .contentShape(Rectangle())
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let p): panels?.historyHover = w > 0 ? Double(p.x / w) : nil
                case .ended: panels?.historyHover = nil
                }
            }
        }
    }
}

/// 1 min · 10 min · 1 h · 24 h across the card's width, the chosen one raised.
struct RangePicker: View {
    var selection: AppSettings.GraphRange
    var choose: (AppSettings.GraphRange) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(AppSettings.GraphRange.allCases, id: \.self) { range in
                PaperSegment(label: range.label, on: range == selection, fill: true, height: 24) { choose(range) }
            }
        }
        .padding(3)
        .background(PaperWell())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Range")
    }
}

/// A chart's hover stamp in local time: "20:01:37 · 51 s ago" within the minute, "19:54 · 8 min
/// ago" within the day, "Thu 10 Dec 20:02 · 6 d ago" past it, "… · now" under a second. Always the
/// user's time zone, never labelled with another.
enum ChartStamp {
    static func text(_ date: Date, now: Date, timeZone: TimeZone = .current) -> String {
        let ago = max(0, now.timeIntervalSince(date))
        let format = ago < 60 ? "HH:mm:ss" : ago < 86_400 ? "HH:mm" : "EEE d MMM HH:mm"
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.timeZone = timeZone
        f.dateFormat = format
        return "\(f.string(from: date)) · \(ago < 1 ? "now" : self.ago(ago))"
    }

    /// "35 s ago", "4 min ago", "3 h ago", "6 d ago".
    static func ago(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        if s < 60 { return "\(s) s ago" }
        if s < 3600 { return "\(Int((Double(s) / 60).rounded())) min ago" }
        if s < 86_400 { return "\(Int((Double(s) / 3600).rounded())) h ago" }
        return "\(s / 86_400) d ago"
    }
}

/// The hover mark every history chart shares: a line down the chart, a dot on the value and a
/// paper tooltip over it with the local-time stamp and the value (tokens: .tip).
struct ChartHoverMark: View {
    /// One dot per line of the chart, each in its line's colour.
    var dots: [(point: CGPoint, color: Color)]
    var size: CGSize
    var stamp: String
    /// One row per line: "Performance cores 8%" over "Efficiency cores 33%".
    var lines: [String]
    @State private var tip = CGSize(width: 120, height: 40)

    init(point: CGPoint, size: CGSize, color: Color, stamp: String, value: String) {
        self.init(dots: [(point, color)], size: size, stamp: stamp, lines: [value])
    }

    init(dots: [(point: CGPoint, color: Color)], size: CGSize, stamp: String, lines: [String]) {
        self.dots = dots; self.size = size; self.stamp = stamp; self.lines = lines
    }

    /// The gap kept between the tooltip and a dot (its 9 pt mark and ring included).
    static let gap: CGFloat = 10

    /// The tooltip's centre: above the highest dot when it fits, else below the lowest, else beside
    /// them; never over any dot (every reading under the pointer stays in sight), and inside the
    /// chart's width.
    static func tipCenter(points: [CGPoint], size: CGSize, tip: CGSize) -> CGPoint {
        guard let first = points.first else { return CGPoint(x: size.width / 2, y: tip.height / 2) }
        let top = points.map(\.y).min() ?? first.y, bottom = points.map(\.y).max() ?? first.y
        let halfW = tip.width / 2, halfH = tip.height / 2
        let x = min(max(first.x, halfW), max(halfW, size.width - halfW))
        if top - gap - tip.height >= 0 { return CGPoint(x: x, y: top - gap - halfH) }
        if bottom + gap + tip.height <= size.height { return CGPoint(x: x, y: bottom + gap + halfH) }
        // A chart too short for either: beside the dots, on the side with more room.
        let y = min(max((top + bottom) / 2, halfH), max(halfH, size.height - halfH))
        let right = first.x + gap + tip.width <= size.width || first.x < size.width / 2
        return CGPoint(x: right ? first.x + gap + halfW : first.x - gap - halfW, y: y)
    }

    static func tipCenter(point: CGPoint, size: CGSize, tip: CGSize) -> CGPoint {
        tipCenter(points: [point], size: size, tip: tip)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let x = dots.first?.point.x {
                Path { p in
                    p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: size.height))
                }
                .stroke(Theme.rule, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            ForEach(dots.indices, id: \.self) { i in
                Circle().fill(dots[i].color).overlay(Circle().stroke(Theme.sheet, lineWidth: 2)).frame(width: 9, height: 9).position(dots[i].point)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(stamp).font(.system(size: 11)).foregroundStyle(Theme.muted)
                ForEach(lines.indices, id: \.self) { i in
                    Text(lines[i]).font(Theme.number(13)).foregroundStyle(Color.primary)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .paperSheet(Theme.sheet)
            .overlay(RoundedRectangle(cornerRadius: Paper.radius).strokeBorder(Theme.shadow.opacity(0.12), lineWidth: 1))
            .fixedSize()
            .onGeometryChange(for: CGSize.self) {
                $0.size
            } action: {
                tip = $0
            }
            .position(Self.tipCenter(points: dots.map(\.point), size: size, tip: tip))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A panel's lead (Panels mockup): the reading in the display face and the part's colour with a
/// line after it, then its last 10 minutes as an area under the shared hover mark. A reading Heron
/// keeps no history of (`item` nil) draws the number alone, never an empty chart.
struct PanelHero: View {
    var number: String
    var sub: String
    var color: Color
    var item: HistoryItem?
    /// The chart's top; nil scales to the highest value shown (a percentage: 100%).
    var fixedMax: Double?
    @Environment(Monitor.self) private var monitor
    @Environment(AppSettings.self) private var settings
    @State private var hover: Double?

    /// The panel's chart always covers the last 10 minutes.
    static let range = AppSettings.GraphRange.tenMinutes

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(number).font(Theme.display(34)).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.6)
                if !sub.isEmpty { Text(sub).font(.system(size: 13)).foregroundStyle(Theme.muted).lineLimit(1) }
            }
            if let item {
                let values = monitor.history.series(item.source, seconds: Self.range.rawValue, points: 60)
                if values.count > 1 { chart(item, values: values) }
            }
        }
    }

    private func chart(_ item: HistoryItem, values: [Double]) -> some View {
        let top = fixedMax ?? (item.unit == .percent ? 1 : max(values.max() ?? 0, 0.0001) * 1.1)
        let coverage = TimeAxis.coverage(recorded: monitor.history.seconds(item.source), range: Self.range.rawValue)
        return GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack(alignment: .topLeading) {
                TimeCovered(fraction: coverage) {
                    Sparkline(values: values, color: color, fixedMax: top, lineWidth: 2, fill: true)
                }
                if let i = hover.flatMap({ HistoryView.index(at: $0, count: values.count, coverage: coverage) }) {
                    let n = values.count
                    let x = w * (1 - coverage) + (n > 1 ? w * coverage * CGFloat(i) / CGFloat(n - 1) : w)
                    let y = h - h * CGFloat(min(1, max(0, values[i] / top)))
                    let ago = HistoryView.secondsAgo(index: i, count: n, span: coverage * Double(Self.range.rawValue))
                    ChartHoverMark(
                        point: CGPoint(x: x, y: y), size: geo.size, color: color,
                        stamp: ChartStamp.text(Date().addingTimeInterval(-ago), now: Date()),
                        value: HistoryView.text(values[i], item.unit, settings))
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let p): hover = w > 0 ? Double(p.x / w) : nil
                case .ended: hover = nil
                }
            }
        }
        .frame(height: 64)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.title), last 10 minutes")
    }
}
