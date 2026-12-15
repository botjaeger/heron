import HeronCore
import SwiftUI

/// One tile of the mini window: a metric, half or full width. The metrics are the menu bar
/// item's (`MenuItemKind`), so a tile and its menu bar item read the same value the same way.
public struct MiniTile: Codable, Equatable, Identifiable, Sendable {
    public var kind: MenuItemKind
    /// Full width: both columns, with a graph; half width: one column, with a bar.
    public var wide: Bool
    public var id: String { kind.rawValue }

    public init(kind: MenuItemKind, wide: Bool) { self.kind = kind; self.wide = wide }

    public static let defaults: [MiniTile] = [
        .init(kind: .cpu, wide: true), .init(kind: .gpu, wide: false), .init(kind: .memory, wide: false),
        .init(kind: .network, wide: true), .init(kind: .temperature, wide: false), .init(kind: .battery, wide: false),
    ]

    /// A stored list made whole: one tile per metric (the first wins); an empty list becomes the
    /// default, so the window always has a tile.
    static func cleaned(_ stored: [MiniTile]) -> [MiniTile] {
        var seen = Set<MenuItemKind>()
        let result = stored.filter { seen.insert($0.kind).inserted }
        return result.isEmpty ? defaults : result
    }
}

extension MenuItemKind {
    /// The overview section whose panel a mini window tile opens: temperatures and fans live in Sensors.
    public var part: OverviewPart {
        switch self {
        case .cpu: return .cpu
        case .gpu: return .gpu
        case .memory: return .memory
        case .network: return .network
        case .disk: return .disk
        case .temperature, .fans: return .sensors
        case .battery: return .battery
        case .ai: return .ai
        }
    }
}

/// What a tile shows, read with the menu bar item's own rules: its value, its warning
/// (`MenuBarSegment.isWarning`) and whether this Mac has the reading at all (`MenuBarLabel.hasSource`).
@MainActor
struct MiniReading {
    var title: String
    var value: String
    /// 0...1 for the half tile's bar; nil draws no bar.
    var fraction: Double?
    /// Recent values for the full tile's graph, oldest first, each 0...1.
    var series: [Double]
    var color: Color
    var isWarning: Bool
    /// No readings yet (`Snapshot.awaitingReadings`): the tile keeps its size and draws no number.
    var waiting: Bool

    /// Nil when this Mac cannot provide the reading (no battery, no fans, no AI account): the tile
    /// is left out, never drawn with a placeholder.
    static func make(_ kind: MenuItemKind, snapshot s: Snapshot, history: MetricHistory, settings: AppSettings, ai: AIUsageService?) -> MiniReading? {
        let style = settings.style(of: kind)
        // Fans and temperatures are read the way the tile draws them, not the menu bar's look.
        let sourceStyle: MenuItemStyle? = kind == .fans ? .rpm : style
        guard MenuBarLabel.hasSource(kind, style: sourceStyle, in: s, ai: ai) else { return nil }
        let segment = MenuBarSegment(kind: kind, style: style, snapshot: s, history: history, settings: settings, ai: ai)
        let waiting = s.awaitingReadings && kind != .ai
        func graph(_ values: [Double]) -> [Double] {
            let top = max(values.max() ?? 0, 1)
            return values.map { $0 / top }
        }
        switch kind {
        case .cpu:
            let v = s.cpu?.total ?? 0
            return .init(title: "CPU", value: Format.percent(v), fraction: v, series: history[.cpu].last(30), color: Theme.cpu, isWarning: segment.isWarning, waiting: waiting)
        case .gpu:
            let v = s.gpu?.device ?? 0
            return .init(title: "GPU", value: Format.percent(v), fraction: v, series: history[.gpu].last(30), color: Theme.gpu, isWarning: segment.isWarning, waiting: waiting)
        case .memory:
            let v = s.memory?.usedFraction ?? 0
            return .init(
                title: "Memory", value: Format.percent(v), fraction: v, series: history[.memory].last(30), color: Theme.memory, isWarning: segment.isWarning, waiting: waiting)
        case .network:
            let down = Format.rate(s.network?.downBytesPerSecond ?? 0, bits: settings.networkInBits)
            let up = Format.rate(s.network?.upBytesPerSecond ?? 0, bits: settings.networkInBits)
            return .init(
                title: "Network", value: "↓ \(down)  ↑ \(up)", fraction: nil, series: graph(history.series(.networkDown, seconds: 60, points: 30)),
                color: Theme.network, isWarning: false, waiting: waiting)
        case .disk:
            guard let root = s.rootVolume else { return nil }
            return .init(
                title: "Disk", value: "\(Format.diskBytes(root.available)) free", fraction: root.usedFraction, series: [], color: .primary,
                isWarning: segment.isWarning, waiting: waiting)
        case .temperature:
            let sensor = settings.menuBarSensor
            guard let c = SensorSummary.value(sensor, in: s) else { return nil }
            let title = sensor == .hottest ? "Hottest" : "\(sensor.rawValue.uppercased()) temperature"
            // The graph is the history of the very reading shown: the hottest sensor's, or the CPU
            // average's. GPU and SSD keep no history, so their full tile draws a bar instead.
            let past: Metric? =
                switch sensor {
                case .hottest: .temperature
                case .cpu: .cpuTemperature
                case .gpu, .ssd: nil
                }
            return .init(
                title: title, value: Format.temperature(c, unit: settings.temperatureUnit), fraction: min(c / Warnings.barScaleCelsius, 1),
                series: past.map { history[$0].last(30).map { min($0 / Warnings.barScaleCelsius, 1) } } ?? [], color: .primary,
                isWarning: segment.isWarning, waiting: waiting)
        case .fans:
            guard let rpm = FanSummary.rpm(s.fans) else { return nil }
            return .init(
                title: "Fans", value: Format.rpm(rpm), fraction: FanSummary.fraction(s.fans), series: [], color: Theme.fan, isWarning: segment.isWarning,
                waiting: waiting)
        case .battery:
            guard let b = s.battery, b.present else { return nil }
            return .init(
                title: b.isCharging ? "Battery, charging" : "Battery", value: Format.percent(b.percent), fraction: b.percent,
                series: history[.battery].last(30), color: Theme.memory, isWarning: segment.isWarning, waiting: waiting)
        case .ai:
            guard let service = ai, let entry = AIMenuBarItem(service: service, settings: settings).entries.first else { return nil }
            let line = entry.line
            return .init(
                title: "\(line.account.provider.name) \(line.metric.title)", value: AIMenuBarItem.valueText(line, settings.aiUsage.display),
                fraction: line.remainingFraction, series: [], color: Theme.ai, isWarning: entry.tone == .warning, waiting: false)
        }
    }
}

/// The mini window's content: the tiles the user picked, two columns, a full tile across both.
/// Edit shows each tile's size and remove controls, the metrics not shown yet, and lets the tiles
/// be dragged into a new order. Clicking a tile opens its panel (`open`).
public struct MiniWindowView: View {
    @Environment(Monitor.self) private var monitor
    @Environment(AppSettings.self) private var settings
    @Environment(AIUsageService.self) private var ai
    @Binding var editing: Bool
    var open: (OverviewPart) -> Void
    var close: () -> Void
    /// The tile a dragged tile is over: outlined, it is where the drop puts it.
    @State private var target: MenuItemKind?

    public static let width: CGFloat = 300
    static let gap: CGFloat = 8

    public init(editing: Binding<Bool>, open: @escaping (OverviewPart) -> Void = { _ in }, close: @escaping () -> Void = {}) {
        _editing = editing; self.open = open; self.close = close
    }

    /// The tiles this Mac can fill, with their readings.
    private var shown: [(tile: MiniTile, reading: MiniReading)] {
        settings.miniTiles.compactMap { tile in
            MiniReading.make(tile.kind, snapshot: monitor.snapshot, history: monitor.history, settings: settings, ai: ai).map { (tile, $0) }
        }
    }

    /// Metrics with a reading on this Mac that have no tile yet.
    private var addable: [MenuItemKind] {
        MenuItemKind.allCases.filter { kind in
            !settings.miniTiles.contains { $0.kind == kind }
                && MiniReading.make(kind, snapshot: monitor.snapshot, history: monitor.history, settings: settings, ai: ai) != nil
        }
    }

    public var body: some View {
        // Remove counts the tiles drawn, not the tiles stored: a Battery tile on a Mac without a
        // battery is never drawn, so it cannot be the one that keeps the window from going empty.
        let items = shown
        // One half tile: the window shrinks to that column instead of carrying an empty one.
        // Editing keeps the full width for the Add row.
        let narrow = !editing && items.count == 1 && !items[0].tile.wide
        VStack(alignment: .leading, spacing: 8) {
            header(narrow: narrow)
            MiniGrid(spacing: Self.gap) {
                ForEach(items, id: \.tile.id) { item in
                    tile(item.tile, item.reading, drawn: items.count)
                        .layoutValue(key: MiniGrid.Wide.self, value: item.tile.wide)
                }
            }
            if items.isEmpty, !editing {
                // Every stored tile lacks a reading on this Mac (a Battery tile on a desktop).
                Text("Nothing to show on this Mac. Choose Edit to add a metric.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            if editing, !addable.isEmpty { addRow }
        }
        .padding(10)
        .frame(width: narrow ? Self.narrowWidth : Self.width)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// One column and the window's padding.
    static let narrowWidth: CGFloat = (width - 20 - gap) / 2 + 20

    /// `narrow`: the title gives way so Edit and close keep their room.
    private func header(narrow: Bool) -> some View {
        HStack(spacing: 8) {
            HeronGlyph(ink: Theme.muted).frame(width: 14, height: 14)
            if !narrow {
                Text(editing ? "Drag to reorder" : "Heron").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 0)
            Button(editing ? "Done" : "Edit") { editing.toggle() }
                .buttonStyle(MiniEditButtonStyle(prominent: editing))
            Button {
                close()
            } label: {
                Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.muted)
            .accessibilityLabel("Close mini window")
            .help("Close mini window")
        }
        .frame(height: 24)
    }

    @ViewBuilder
    private func tile(_ tile: MiniTile, _ r: MiniReading, drawn: Int) -> some View {
        let ink = r.isWarning ? Theme.warning : r.color
        let body = VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                if editing { HeronIconView(.grip, size: 12).foregroundStyle(Theme.muted) }
                Text(r.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted).lineLimit(1)
                Spacer(minLength: 0)
                if editing {
                    Button {
                        settings.removeMiniTile(tile.kind)
                    } label: {
                        Image(systemName: "minus").font(.system(size: 8, weight: .bold)).frame(width: 18, height: 18)
                            .background(Circle().fill(Color.primary.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                    .disabled(drawn < 2)
                    .accessibilityLabel("Remove \(r.title)")
                }
            }
            .frame(height: 18)
            Text(r.value)
                .font(.system(size: tile.wide ? 22 : 20, weight: .semibold).monospacedDigit())
                .foregroundStyle(ink)
                .lineLimit(1).minimumScaleFactor(0.6)
                .opacity(r.waiting ? 0 : 1)
                .padding(.top, 4)
            if tile.wide, !r.series.isEmpty {
                MiniBars(values: r.series, color: ink).frame(height: 26).padding(.top, 6).opacity(r.waiting ? 0 : 1)
            } else if let f = r.fraction {
                MiniMeter(fraction: f, color: ink).padding(.top, 8).opacity(r.waiting ? 0 : 1)
            }
            if editing {
                Picker("\(r.title) tile size", selection: Binding(get: { tile.wide }, set: { settings.setMiniTileWide(tile.kind, $0) })) {
                    Text("Half").tag(false)
                    Text("Full").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
                .padding(.top, 8)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.card))
        .overlay {
            if editing { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [4, 3])) }
        }
        .overlay {
            if target == tile.kind { RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.accent, lineWidth: 2) }
        }
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: editing ? .contain : .combine)
        .accessibilityLabel(editing ? r.title : "\(r.title), \(r.waiting ? "no reading yet" : r.value)")
        .contextMenu {
            Button("Half Width") { settings.setMiniTileWide(tile.kind, false) }.disabled(!tile.wide)
            Button("Full Width") { settings.setMiniTileWide(tile.kind, true) }.disabled(tile.wide)
            Divider()
            Button("Remove") { settings.removeMiniTile(tile.kind) }.disabled(drawn < 2)
        }
        if editing {
            body
                // Dropped on a tile, the dragged one takes its place (`OverviewArrange.move`, as
                // Settings › Overview orders sections). The order changes on the drop only: moving
                // tiles under the pointer while it hovers made them swap back and forth.
                .draggable(tile.kind.rawValue) {
                    Text(r.title).font(.system(size: 12, weight: .semibold)).padding(8).background(RoundedRectangle(cornerRadius: 8).fill(Theme.card))
                }
                .dropDestination(for: String.self) { items, _ in
                    guard let raw = items.first, let kind = MenuItemKind(rawValue: raw) else { return false }
                    settings.moveMiniTile(kind, onto: tile.kind)
                    return true
                } isTargeted: { over in
                    target = over ? tile.kind : (target == tile.kind ? nil : target)
                }
                .accessibilityAction(named: "Move earlier") { settings.stepMiniTile(tile.kind, by: -1) }
                .accessibilityAction(named: "Move later") { settings.stepMiniTile(tile.kind, by: 1) }
        } else {
            Button {
                open(tile.kind.part)
            } label: {
                body
            }
            .buttonStyle(.plain)
            .help("Open the \(tile.kind.part.title) panel")
        }
    }

    private var addRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Rectangle().fill(Color.primary.opacity(0.14)).frame(height: 1)
            Text("Add").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
            MiniFlow(spacing: 6) {
                ForEach(addable) { kind in
                    Button {
                        settings.addMiniTile(kind)
                    } label: {
                        HStack(spacing: 5) {
                            HeronIconView(.plus, size: 10)
                            Text(kind.title)
                        }
                    }
                    .buttonStyle(FooterButtonStyle())
                    .accessibilityLabel("Add \(kind.title)")
                }
            }
        }
        .padding(.top, 2)
    }
}

/// Edit / Done: Done is the accent, like a sheet's default button.
private struct MiniEditButtonStyle: ButtonStyle {
    var prominent: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .padding(.horizontal, 10).frame(height: 22)
            .background(
                prominent ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.primary.opacity(configuration.isPressed ? 0.16 : 0.08)),
                in: RoundedRectangle(cornerRadius: 6)
            )
            .contentShape(Rectangle())
    }
}

/// The half tile's bar.
struct MiniMeter: View {
    var fraction: Double
    var color: Color
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.track)
                Capsule().fill(color).frame(width: geo.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

/// The full tile's graph: one bar per reading, oldest on the left, drawn in one `Canvas` (never a
/// view per bar) and never more bars than fit at 3 pt each.
struct MiniBars: View {
    var values: [Double]
    var color: Color
    var body: some View {
        Canvas { context, size in
            let shown = Array(values.suffix(max(1, Int(size.width / 3))))
            guard !shown.isEmpty else { return }
            let step = size.width / CGFloat(shown.count)
            for (i, v) in shown.enumerated() {
                let h = max(2, size.height * min(max(v, 0), 1))
                let rect = CGRect(x: CGFloat(i) * step, y: size.height - h, width: max(1, step - 2), height: h)
                context.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(color.opacity(0.85)))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Two columns; a wide child spans both, a half child takes the next free column (a half tile
/// before a wide one ends its row alone).
struct MiniGrid: Layout {
    var spacing: CGFloat

    struct Wide: LayoutValueKey { static let defaultValue = false }

    private func rows(_ subviews: Subviews) -> [[Int]] { Self.rows(subviews.map { $0[Wide.self] }) }

    /// Which tiles share a row, by index: a wide tile alone, half tiles in pairs.
    static func rows(_ wide: [Bool]) -> [[Int]] {
        var rows: [[Int]] = []
        var open: [Int] = []
        for (i, isWide) in wide.enumerated() {
            if isWide {
                if !open.isEmpty { rows.append(open); open = [] }
                rows.append([i])
            } else {
                open.append(i)
                if open.count == 2 { rows.append(open); open = [] }
            }
        }
        if !open.isEmpty { rows.append(open) }
        return rows
    }

    private func frames(width: CGFloat, subviews: Subviews) -> [CGRect] {
        let half = (width - spacing) / 2
        var frames = Array(repeating: CGRect.zero, count: subviews.count)
        var y: CGFloat = 0
        for row in rows(subviews) {
            let wide = row.count == 1 && subviews[row[0]][Wide.self]
            let w = wide ? width : half
            let h = row.map { subviews[$0].sizeThatFits(ProposedViewSize(width: w, height: nil)).height }.max() ?? 0
            for (n, i) in row.enumerated() { frames[i] = CGRect(x: CGFloat(n) * (half + spacing), y: y, width: w, height: h) }
            y += h + spacing
        }
        return frames
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 280
        let height = frames(width: width, subviews: subviews).map(\.maxY).max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (frame, s) in zip(frames(width: bounds.width, subviews: subviews), subviews) {
            s.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }
}

/// Buttons in rows that wrap: the Add row.
struct MiniFlow: Layout {
    var spacing: CGFloat

    private func frames(width: CGFloat, subviews: Subviews) -> [CGRect] {
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        return subviews.map { s in
            let size = s.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            defer { x += size.width + spacing; rowHeight = max(rowHeight, size.height) }
            return CGRect(origin: CGPoint(x: x, y: y), size: size)
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 280
        return CGSize(width: width, height: frames(width: width, subviews: subviews).map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (frame, s) in zip(frames(width: bounds.width, subviews: subviews), subviews) {
            s.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }
}
