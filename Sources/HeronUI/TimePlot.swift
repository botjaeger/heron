import HeronCore
import SwiftUI

/// Heron's one chart over time (Apple HIG boards): the Heron window's pages, a side panel's lead and
/// a row's history all draw it. The scale stands in its own room at the right, never under the
/// curve; the time runs under it; the mark under the pointer gives the local time and every value.
struct TimePlot: View {
    /// One curve; the first is the chart's own (filled), the others come with it on the same scale.
    struct Line {
        var name: String
        var values: [Double]
        var color: Color
        var dashed = false
        /// Its area is filled under the curve.
        var fill = false
    }
    var lines: [Line]
    /// The value at the chart's top.
    var top: Double
    var unit: HistoryItem.Unit
    /// The share of the time axis there are readings for.
    var coverage: Double
    var range: AppSettings.GraphRange
    /// The room at the right for the scale.
    var room: CGFloat = 52
    /// The time axis names its middle too; a side panel names its ends only.
    var middle = true
    /// Where the pointer is across the plot, 0...1.
    @Binding var hover: Double?
    @Environment(AppSettings.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let dash = StrokeStyle(lineWidth: 1.5, dash: [4, 3])

    /// The chart's top for readings with no maximum of their own: the next round number, so the
    /// scale reads "10 W" and "5 W", not "8.7 W" and "4.4 W".
    static func scale(_ highest: Double, unit: HistoryItem.Unit) -> Double {
        guard highest > 0 else { return 1 }
        // Memory counts in 1024s: round within its own unit.
        var step = 1.0
        if unit == .bytes { while highest / step >= 1024 { step *= 1024 } }
        let value = highest / step
        let power = pow(10, floor(log10(value)))
        let round = [1, 2, 4, 5, 6, 8, 10].first { $0 * power >= value * 1.02 } ?? 20
        return round * power * step
    }

    /// "10 min ago", "5 min", "Now".
    static func times(_ range: AppSettings.GraphRange) -> [String] {
        let middle: String
        switch range {
        case .oneMinute: middle = "30 s"
        case .tenMinutes: middle = "5 min"
        case .oneHour: middle = "30 min"
        case .oneDay: middle = "12 hours"
        }
        return [HistoryView.ago(range), middle, "Now"]
    }

    var body: some View {
        VStack(spacing: 5) {
            GeometryReader { geo in plot(geo.size) }
                .padding(.trailing, room)
            HStack(spacing: 0) {
                let times = Self.times(range)
                Text(times[0]).frame(maxWidth: .infinity, alignment: .leading)
                if middle { Text(times[1]).frame(maxWidth: .infinity) }
                Text(times[2]).frame(maxWidth: .infinity, alignment: .trailing)
            }
            .lineLimit(1)
            .padding(.trailing, room)
        }
        .font(.system(size: 11)).foregroundStyle(Theme.muted).monospacedDigit()
    }

    @ViewBuilder private func plot(_ size: CGSize) -> some View {
        let w = size.width, h = size.height
        if let lead = lines.first, lead.values.count > 1 {
            ZStack(alignment: .topLeading) {
                PlotGuides()
                TimeCovered(fraction: coverage) {
                    ZStack {
                        ForEach(lines.indices.reversed(), id: \.self) { i in
                            if lines[i].dashed {
                                CurveShape(values: lines[i].values, top: top).stroke(lines[i].color, style: Self.dash)
                            } else {
                                Sparkline(values: lines[i].values, color: lines[i].color, fixedMax: top, lineWidth: 1.8, fill: lines[i].fill)
                            }
                        }
                    }
                }
                scale(top, y: 0, w: w)
                scale(top / 2, y: h / 2, w: w)
                // The curve's floor is 0 °C, which reads 32° in Fahrenheit.
                Text(unit == .temperature && settings.temperatureUnit == .fahrenheit ? HistoryView.text(0, unit, settings) : "0").fixedSize()
                    .frame(width: room - 7, alignment: .leading).position(x: w + 7 + (room - 7) / 2, y: h)
                if let i = hover.flatMap({ HistoryView.index(at: $0, count: lead.values.count, coverage: coverage) }) {
                    mark(at: i, size: size).transition(Motion.tipIn)
                }
            }
            .animation(Motion.on(Motion.tip, reduce: reduceMotion), value: hover == nil)
            .contentShape(Rectangle())
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let p): hover = w > 0 && p.x <= w ? Double(p.x / w) : nil
                case .ended: hover = nil
                }
            }
        } else {
            Text("Collecting…").font(.system(size: 12)).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// A value of the scale, right of the plot, centred on its guide.
    private func scale(_ value: Double, y: CGFloat, w: CGFloat) -> some View {
        Text(HistoryView.text(value, unit, settings).replacingOccurrences(of: ".0 ", with: " ")).lineLimit(1).minimumScaleFactor(0.7)
            .frame(width: room - 7, alignment: .leading).position(x: w + 7 + (room - 7) / 2, y: y)
    }

    private func mark(at i: Int, size: CGSize) -> some View {
        let n = lines[0].values.count
        let x = size.width * (1 - coverage) + (n > 1 ? size.width * coverage * CGFloat(i) / CGFloat(n - 1) : size.width)
        let ago = HistoryView.secondsAgo(index: i, count: n, span: coverage * Double(range.rawValue))
        let shown = lines.filter { $0.values.indices.contains(i) }
        // A dot on every line, and a row per line in the readout.
        return ChartHoverMark(
            dots: shown.map { (CGPoint(x: x, y: size.height * (1 - CGFloat(min(1, max(0, $0.values[i] / top))))), $0.color) }, size: size,
            stamp: ChartStamp.text(Date().addingTimeInterval(-ago), now: Date()),
            lines: shown.map { (lines.count > 1 ? "\($0.name) " : "") + HistoryView.text($0.values[i], unit, settings) })
    }
}

/// A plot's guides: dashed at the top and half way, solid at zero.
private struct PlotGuides: View {
    var body: some View {
        Canvas { ctx, size in
            func line(_ y: CGFloat, dash: [CGFloat]) {
                let path = Path { p in
                    p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y))
                }
                ctx.stroke(path, with: .color(Theme.rule), style: StrokeStyle(lineWidth: 1, dash: dash))
            }
            line(0.5, dash: [3, 3])
            line((size.height / 2).rounded() + 0.5, dash: [3, 3])
            line(size.height - 0.5, dash: [])
        }
        .accessibilityHidden(true)
    }
}

/// A curve alone, for a dashed stroke.
private struct CurveShape: Shape {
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
