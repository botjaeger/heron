import HeronCore
import SwiftUI

// The Heron window's Overview page (Apple HIG boards): Right now, the hero with the Mac's state in
// big type over a wave of its last minutes; under it every other thing that needs a look, one row
// each; then a tile per section in the overview's order, Fans and AI Usage with them.

// MARK: - What Right now says

/// The hero's state, a pure function of the readings and the settings (tests check it): the most
/// serious issue `StatusPill.issues` lists, else All cool. Every threshold and its words come from
/// `Warnings`.
struct RightNow: Equatable {
    enum Kind: String, CaseIterable { case cool, hot, busy, fans, memory, disk, battery }

    /// The hero's wave: a history scaled 0...`top`.
    struct Chart: Equatable {
        var source: HistorySource
        var seconds: Int
        var top: Double
    }

    var kind: Kind
    var title: String
    var line: String
    /// The page its button opens.
    var page: HeronPage
    /// The wave, or (a reading with no history: the disk) a level now.
    var chart: Chart?
    /// The level now, 0...1, for a state without a history.
    var level: Double?
    /// "Hottest 71° now", the threshold's words, and the span the wave covers.
    var nowLabel: String
    var thresholdLabel: String?
    var span: String?

    /// The colours: warm when all is cool, red when the Mac needs a look.
    var tone: HeroTone { kind == .cool ? .warm : .hot }

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    /// Every state that needs a look, in order; all cool when none does. The hero shows the first,
    /// the card under it the others.
    @MainActor static func states(_ s: Snapshot, settings: AppSettings) -> [RightNow] {
        let s = s.showing(settings.overviewDrives), unit = settings.temperatureUnit
        func temperature(_ c: Double) -> String { Format.temperature(c, unit: unit) }
        var states: [RightNow] = []
        var seen: [StatusPill.Subject] = []
        let tooHot = "Too hot from \(temperature(Warnings.hotCelsius))"
        let tenMinutes = 600, lastTen = "Last 10 min"
        let fans = fansSentence(s).map { " \($0)" } ?? ""
        let hottestWave = Chart(source: .metric(.temperature), seconds: tenMinutes, top: Warnings.barScaleCelsius)
        for issue in StatusPill.issues(s) where !seen.contains(issue.subject) {
            seen.append(issue.subject)
            switch issue.subject {
            case .hot:
                let cpu = SensorSummary.value(.cpu, in: s), gpu = SensorSummary.value(.gpu, in: s)
                let name: String, celsius: Double, page: OverviewPart
                if let hottest = s.hottest, Warnings.isHot(hottest.celsius) {
                    (name, celsius) = (hottest.name, hottest.celsius)
                    switch hottest.group {
                    case .cpu, .cpuPerformance, .cpuEfficiency: page = .cpu
                    case .gpu: page = .gpu
                    default: page = .sensors
                    }
                } else if let cpu, Warnings.isHot(cpu) {
                    (name, celsius, page) = ("The CPU", cpu, .cpu)
                } else {
                    (name, celsius, page) = ("The GPU", gpu ?? Warnings.hotCelsius, .gpu)
                }
                states.append(
                    RightNow(
                        kind: .hot, title: "Too hot", line: "\(name) is at \(temperature(celsius)).\(fans)", page: .section(page), chart: hottestWave,
                        nowLabel: "Hottest \(temperature(celsius)) now", thresholdLabel: tooHot, span: lastTen))
            case .busy:
                let gpuOnly = !Warnings.isBusy(lowestLastMinute: s.cpuLowestLastMinute)
                let name = gpuOnly ? "GPU" : "CPU"
                let load = gpuOnly ? (s.gpu?.device ?? 0) : (s.cpu?.total ?? 0)
                let cores = s.cpu?.cores.count ?? 0
                // A process's share of the whole Mac, as the overview's CPU card says it (never per core).
                let top =
                    gpuOnly || cores == 0
                    ? nil : s.topCPU.first.map { " \($0.title) uses \(Format.percent(ProcessUsage.cpuShare($0.cpu, cores: cores))) of the CPU." }
                states.append(
                    RightNow(
                        kind: .busy, title: "Busy", line: "The \(name) is at \(Format.percent(load)) for the last minute.\(top ?? "")",
                        page: .section(gpuOnly ? .gpu : .cpu), chart: Chart(source: .metric(gpuOnly ? .gpu : .cpu), seconds: tenMinutes, top: 1),
                        nowLabel: "\(name) \(Format.percent(load)) now", thresholdLabel: "Busy from \(Format.percent(Warnings.busyLoad)) for a minute",
                        span: lastTen))
            case .fans:
                let fraction = FanSummary.fraction(s.fans) ?? 0
                let hottest = s.hottest.map { " Hottest sensor \(temperature($0.celsius))." } ?? ""
                states.append(
                    RightNow(
                        kind: .fans, title: "Fans near maximum", line: "The fans run at \(Format.percent(fraction)).\(hottest)", page: .section(.sensors),
                        chart: s.hottest == nil ? nil : hottestWave, level: s.hottest == nil ? fraction : nil,
                        nowLabel: s.hottest.map { "Hottest \(temperature($0.celsius)) now" } ?? "Fans \(Format.percent(fraction)) now",
                        thresholdLabel: s.hottest == nil ? "Near maximum from \(Format.percent(Warnings.fansNearMax))" : tooHot,
                        span: s.hottest == nil ? nil : lastTen))
            case .memory:
                guard let m = s.memory else { continue }
                let pressure = m.pressurePercent
                states.append(
                    RightNow(
                        kind: .memory, title: m.pressure == .critical ? "Memory pressure critical" : "Memory pressure high",
                        line: "\(Format.bytes(m.used)) of \(MemorySummary.installed(m.total)) is used.", page: .section(.memory),
                        chart: pressure == nil ? nil : Chart(source: .metric(.memoryPressure), seconds: tenMinutes, top: 1),
                        level: pressure == nil ? m.usedFraction : nil,
                        nowLabel: (pressure.map { "Pressure \(Format.percent($0))" } ?? "Used \(Format.percent(m.usedFraction))") + " now",
                        span: pressure == nil ? nil : lastTen))
            case .disk:
                guard let root = DriveSummary.main(s) else { continue }
                let others = DriveSummary.nearlyFull(s).dropFirst().map { " \($0.name) has \(Format.diskBytes($0.available)) free." }.joined()
                states.append(
                    RightNow(
                        kind: .disk, title: DriveSummary.fullText(s),
                        line: "\(root.name) has \(Format.diskBytes(root.available)) free of \(Format.diskBytes(root.total))." + others,
                        page: .section(.disk), level: root.usedFraction, nowLabel: "Used \(Format.percent(root.usedFraction)) now",
                        thresholdLabel: "Nearly full under \(Format.diskBytes(Warnings.nearlyFullBytes)) free"))
            case .battery:
                guard let b = s.battery else { continue }
                states.append(
                    RightNow(
                        kind: .battery, title: "Low battery", line: "\(Format.percent(b.percent)) left. The Mac is not plugged in.", page: .section(.battery),
                        chart: Chart(source: .metric(.battery), seconds: 3 * 3600, top: 1), nowLabel: "Charge \(Format.percent(b.percent)) now",
                        thresholdLabel: "Low under \(Format.percent(Warnings.lowBattery))", span: "Last 3 hours"))
            }
        }
        return states.isEmpty ? [cool(s, settings: settings)] : states
    }

    /// "The fans run at 32%."; nil without fans.
    private static func fansSentence(_ s: Snapshot) -> String? {
        guard let rpm = FanSummary.rpm(s.fans) else { return nil }
        if rpm <= 0 { return "The fans are off." }
        return FanSummary.fraction(s.fans).map { "The fans run at \(Format.percent($0))." }
    }

    @MainActor static func cool(_ s: Snapshot, settings: AppSettings) -> RightNow {
        func temperature(_ c: Double) -> String { Format.temperature(c, unit: settings.temperatureUnit) }
        if let hottest = s.hottest {
            return RightNow(
                kind: .cool, title: "All cool",
                line: ["Hottest sensor \(temperature(hottest.celsius)).", fansSentence(s)].compactMap { $0 }.joined(separator: " "), page: .section(.sensors),
                chart: Chart(source: .metric(.temperature), seconds: 600, top: Warnings.barScaleCelsius), nowLabel: "Hottest \(temperature(hottest.celsius)) now",
                thresholdLabel: "Too hot from \(temperature(Warnings.hotCelsius))", span: "Last 10 min")
        }
        // No named sensor: the CPU's load, which every Mac gives.
        return RightNow(
            kind: .cool, title: "All cool", line: ["Nothing needs a look.", fansSentence(s)].compactMap { $0 }.joined(separator: " "), page: .section(.cpu),
            chart: Chart(source: .metric(.cpu), seconds: 600, top: 1), nowLabel: s.cpu.map { "CPU \(Format.percent($0.total)) now" } ?? "", span: "Last 10 min")
    }
}

/// A row of the card under the hero: something else that needs a look, and the page about it.
struct AlsoItem: Equatable, Identifiable {
    var title: String
    var detail: String?
    var page: HeronPage
    /// Red, or amber for a limit that is only low.
    var urgent: Bool
    var id: String { title }

    /// Most rows of AI limits; the last one says how many more there are.
    static let mostLimits = 3

    /// The states the hero does not show, then the picked AI limits that need a look.
    @MainActor static func items(_ states: [RightNow], limits: [AILimitLine], settings: AppSettings, now: Date = Date()) -> [AlsoItem] {
        states.dropFirst().map { AlsoItem(title: $0.title, detail: $0.line, page: $0.page, urgent: true) } + Self.limits(limits, settings: settings, now: now)
    }

    /// The limits that run out (critical, low, burning fast), are used up, or are lost at the reset.
    @MainActor static func limits(_ lines: [AILimitLine], settings: AppSettings, now: Date) -> [AlsoItem] {
        let o = settings.aiUsage
        let board = AIPriorityBoard(lines: lines, options: o.boardOptions, now: now)
        // A pinned limit is listed apart from the ones that run out: it needs a look like them.
        let entries = board.pinned.filter { $0.reason != nil } + board.runningOut + board.usedUp + board.useItOrLoseIt
        var items = entries.prefix(mostLimits).compactMap { item($0, o, now: now) }
        let rest = entries.count - items.count
        if rest > 0, let last = items.indices.last {
            items[last].detail = [items[last].detail, rest == 1 ? "1 more limit needs a look." : "\(rest) more limits need a look."].compactMap { $0 }.joined(separator: " ")
        }
        return items
    }

    private static func item(_ entry: AIPriorityBoard.Entry, _ o: AIUsageSettings, now: Date) -> AlsoItem? {
        guard let reason = entry.reason else { return nil }
        let line = entry.line
        let name = "\(line.account.provider.name) \(AIText.limitName(line.metric.title))"
        let left = "\(Format.percent(line.remainingFraction ?? 0)) left."
        let reset = AIText.resets(line.resetsAt, clock: o.resetFormat == .clock, now: now).map { "\($0)." }
        func out(_ runway: Double?) -> String? { runway.flatMap { AIDuration.text(seconds: $0, now: now) }.map { "Runs out in \($0) at this pace." } }
        func make(_ title: String, _ parts: [String?], urgent: Bool) -> AlsoItem {
            AlsoItem(title: title, detail: parts.compactMap { $0 }.joined(separator: " "), page: .aiUsage, urgent: urgent)
        }
        switch reason {
        case .low(let severity, _, let runway):
            return make("\(name) \(severity == .critical ? "is nearly used up" : "runs low")", [left, out(runway), reset], urgent: severity == .critical)
        case .usedUp: return make("\(name) is used up", [reset], urgent: true)
        case .burningFast(let runway): return make("\(name) runs out before it resets", [left, out(runway), reset], urgent: true)
        case .useItOrLoseIt: return make("\(name) resets with \(Format.percent(line.remainingFraction ?? 0)) left", [reset], urgent: false)
        }
    }
}

/// The hero's colours (`Theme.Palette.hero*`): its ground, the wave behind, the wave in front and
/// the ink of its small words.
struct HeroTone: Equatable {
    var ground: Color, back: Color, wave: Color, label: Color

    init(_ p: Theme.Palette.Hero) {
        ground = Theme.dynamic(p.ground); back = Theme.dynamic(p.back); wave = Theme.dynamic(p.wave); label = Theme.dynamic(p.label)
    }

    static let warm = HeroTone(Theme.Palette.heroWarm)
    static let hot = HeroTone(Theme.Palette.heroHot)
}

// MARK: - The page

/// Overview: Right now, what else needs a look, the tiles; or, with Edit, the tiles to arrange.
public struct HeronOverviewPage: View {
    /// Opens another page of the window (a button or a tile).
    var open: (HeronPage) -> Void
    /// The page is being edited: its tiles are put in order and hidden here (`OverviewEditor`).
    @Binding var editing: Bool
    /// Readings to draw instead of the monitor's latest (heron-snap).
    var snapshot: Snapshot?
    public init(open: @escaping (HeronPage) -> Void = { _ in }, editing: Binding<Bool> = .constant(false), snapshot: Snapshot? = nil) {
        self.open = open; _editing = editing; self.snapshot = snapshot
    }
    @Environment(Monitor.self) private var monitor
    @Environment(AppSettings.self) private var settings
    @Environment(AIUsageService.self) private var ai: AIUsageService?

    public var body: some View {
        let s = snapshot ?? monitor.snapshot
        PageScroll { width in
            if editing {
                OverviewEditor(snapshot: s, width: width)
            } else {
                Group {
                    let states = RightNow.states(s, settings: settings)
                    RightNowHero(state: states[0]) { open(states[0].page) }
                    let also = AlsoItem.items(states, limits: limits, settings: settings)
                    if !also.isEmpty { AlsoCard(items: also, open: open) }
                    TileGrid(width: width) {
                        ForEach(OverviewTiles.shown(s, settings, ai)) { tile in
                            Button {
                                open(tile.page)
                            } label: {
                                TileCard(tile: tile)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(tile.spoken).accessibilityHint("Opens its page")
                        }
                    }
                }
                .opacity(s.awaitingReadings ? 0 : 1)
            }
        }
    }

    /// The limits picked for the AI card; none while the AI tile is left out.
    private var limits: [AILimitLine] { settings.isTileHidden(.ai) ? [] : AICardModel.picked(ai?.lines ?? [], settings.aiUsage) }
}

/// Right now: the state in big type on its tinted sheet, a wave of its last minutes along the foot
/// with the now, threshold and span tags on it, and the button to its page.
struct RightNowHero: View {
    var state: RightNow
    var action: () -> Void
    @Environment(Monitor.self) private var monitor

    static let height: CGFloat = 178
    static let points = 24

    var body: some View {
        let tone = state.tone
        VStack(alignment: .leading, spacing: 0) {
            Text("RIGHT NOW").font(.system(size: 11, weight: .semibold)).tracking(11 * Paper.labelTracking).foregroundStyle(tone.label)
            // Beside the button, never under it.
            Group {
                Text(state.title).font(Theme.display(36)).lineLimit(1).minimumScaleFactor(0.5)
                Text(state.line).font(.system(size: 14)).lineLimit(2).padding(.top, 2)
            }
            .foregroundStyle(Color.primary)
            .padding(.trailing, state.kind == .cool ? 0 : 150)
            Spacer(minLength: 8)
            // A narrow window drops the span first, then the threshold: a tag is whole or not there.
            ViewThatFits(in: .horizontal) {
                tags(tone, threshold: true, span: true)
                tags(tone, threshold: true, span: false)
                tags(tone, threshold: false, span: false)
            }
        }
        .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 14)
        .frame(maxWidth: .infinity, minHeight: Self.height, maxHeight: Self.height, alignment: .topLeading)
        .overlay(alignment: .topTrailing) {
            if state.kind != .cool { Button("Show \(state.page.title)", action: action).buttonStyle(PaperButtonStyle()).padding(.top, 16).padding(.trailing, 20) }
        }
        .background {
            ZStack(alignment: .bottom) {
                tone.ground
                WaveLayers(values: values, back: tone.back, front: tone.wave).frame(height: 74)
            }
            .clipShape(RoundedRectangle(cornerRadius: PageMetrics.cardRadius))
        }
        .paperSheet(tone.ground, radius: PageMetrics.cardRadius)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Right now: \(state.title). \(state.line)")
    }

    private func tags(_ tone: HeroTone, threshold: Bool, span: Bool) -> some View {
        HStack(spacing: 6) {
            tag(state.nowLabel, ink: .primary)
            if threshold, let text = state.thresholdLabel { tag(text, ink: tone.label) }
            if span, let text = state.span { tag(text, ink: Theme.muted) }
        }
    }

    private func tag(_ text: String, ink: Color) -> some View {
        Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(ink).monospacedDigit().lineLimit(1).fixedSize()
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Theme.sheet, in: RoundedRectangle(cornerRadius: 3))
    }

    /// The wave's values, 0...1: the history scaled to its top, or the level now.
    private var values: [Double] {
        if let chart = state.chart {
            return monitor.history.series(chart.source, seconds: chart.seconds, points: Self.points).map { ($0 / max(chart.top, 0.0001)).unitClamped }
        }
        return state.level.map { [$0.unitClamped, $0.unitClamped] } ?? []
    }
}

/// The card under the hero: a row for everything else that needs a look.
struct AlsoCard: View {
    var items: [AlsoItem]
    var open: (HeronPage) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                let tint = item.urgent ? Theme.warning : Theme.caution
                HStack(spacing: 10) {
                    TintedIcon(icon: .warning, color: tint)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(item.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        if let detail = item.detail { Text(detail).font(.system(size: 11)).foregroundStyle(Theme.muted).monospacedDigit().lineLimit(2) }
                    }
                    Spacer(minLength: 8)
                    Button("Show \(item.page.title)") { open(item.page) }.fixedSize()
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .frame(minHeight: 52)
                .overlay(alignment: .top) { if i > 0 { DashedRule() } }
            }
        }
        .paperSheet(Theme.settingsCard, radius: PageMetrics.cardRadius)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Also needs a look")
    }
}

/// A section's glyph on a square tinted with its colour.
struct TintedIcon: View {
    var icon: HeronIcon
    var color: Color
    var size: CGFloat = 26
    var body: some View {
        HeronIconView(icon, size: size * 16 / 26).foregroundStyle(color)
            .frame(width: size, height: size)
            .background(Theme.Tint.behindGlyph(color), in: RoundedRectangle(cornerRadius: size * 6 / 26))
            .accessibilityHidden(true)
    }
}

// MARK: - Waves

/// A wave of a reading's last minutes: the reading in front, solid; behind it, faint, how high it
/// went round each moment. The front sheet casts a thin shadow upward, as cut paper does.
struct WaveLayers: View {
    /// 0...1, oldest first.
    var values: [Double]
    var back: Color
    var front: Color
    @Environment(\.colorScheme) private var scheme

    /// Behind: the highest value near each point, a little higher than the front.
    static func envelope(_ values: [Double]) -> [Double] {
        let reach = max(1, values.count / 8)
        return values.indices.map { i in
            let near = values[max(0, i - reach)...min(values.count - 1, i + reach)]
            return min(1, (near.max() ?? 0) + 0.12)
        }
    }

    var body: some View {
        if values.count > 1 {
            ZStack {
                WaveShape(values: Self.envelope(values)).fill(back)
                WaveShape(values: values).fill(front).shadow(color: (scheme == .dark ? Theme.shadowDark : Theme.shadow).opacity(0.3), radius: 1.5, y: -1)
            }
            .accessibilityHidden(true)
        }
    }
}

/// A smooth curve through the values, filled down to the foot.
struct WaveShape: Shape {
    var values: [Double]

    /// The lowest value still leaves a line of colour.
    static func y(_ v: Double, height h: CGFloat) -> CGFloat { h - 2 - CGFloat(v) * (h - 12) }

    func path(in rect: CGRect) -> Path {
        var path = Self.curve(values, in: rect.size)
        guard !path.isEmpty else { return path }
        path.addLine(to: CGPoint(x: rect.width, y: rect.height))
        path.addLine(to: CGPoint(x: 0, y: rect.height))
        path.closeSubpath()
        return path
    }

    /// A smooth line through the points (Catmull-Rom as Bézier curves).
    static func curve(_ values: [Double], in size: CGSize) -> Path {
        var p = Path()
        let n = values.count
        guard n > 1 else { return p }
        let pts = values.enumerated().map { CGPoint(x: size.width * CGFloat($0.offset) / CGFloat(n - 1), y: y($0.element, height: size.height)) }
        p.move(to: pts[0])
        for i in 0..<(n - 1) {
            let p0 = pts[max(0, i - 1)], p1 = pts[i], p2 = pts[i + 1], p3 = pts[min(n - 1, i + 2)]
            p.addCurve(
                to: p2, control1: CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6),
                control2: CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6))
        }
        return p
    }
}

// MARK: - Tiles

/// What a tile shows and where it opens.
struct GlanceTile: Identifiable {
    /// Its wave: histories (several as their average) against a full height, or a level now.
    enum Wave: Equatable {
        case history([HistorySource], top: Double?)
        case level(Double)
    }
    var id: OverviewTile
    var title: String
    var value: String
    var valueColor: Color = .primary
    var sub: String?
    var icon: HeronIcon
    var color: Color
    /// Something in it needs a look: its glyph is the warning sign.
    var warns = false
    var wave: Wave?
    var page: HeronPage
    var spoken: String { "\(title): \(value)" + (sub.map { ", \($0)" } ?? "") }
}

/// The overview's tiles (tests check their order and words).
@MainActor enum OverviewTiles {
    /// The tiles this Mac has readings for, in order, hidden ones left out.
    static func shown(_ s: Snapshot, _ settings: AppSettings, _ ai: AIUsageService?) -> [GlanceTile] {
        settings.tileOrder.filter { !settings.isTileHidden($0) }.compactMap { tile($0, s, settings, ai) }
    }

    /// Tiles a row: three, two in a narrow window.
    static func columns(_ width: CGFloat) -> Int { width >= PageMetrics.sideBySide ? 3 : 2 }

    static func tile(_ tile: OverviewTile, _ s: Snapshot, _ settings: AppSettings, _ ai: AIUsageService?) -> GlanceTile? {
        switch tile {
        case .fans: return fans(s)
        case .part(.ai): return ai.flatMap { limits($0, settings) }
        case .part(let part): return section(part, s, settings)
        }
    }

    // swiftlint:disable:next cyclomatic_complexity
    private static func section(_ part: OverviewPart, _ s: Snapshot, _ settings: AppSettings) -> GlanceTile? {
        let s = s.showing(settings.overviewDrives)
        func t(_ c: Double) -> String { Format.temperature(c, unit: settings.temperatureUnit) }
        func make(_ value: String, _ sub: String?, _ wave: GlanceTile.Wave, color: Color = .primary, warns: Bool = false) -> GlanceTile {
            GlanceTile(
                id: .part(part), title: part == .sensors ? "Sensors" : part.pageTitle, value: value, valueColor: color, sub: sub, icon: part.icon, color: part.color,
                warns: warns, wave: wave, page: .section(part))
        }
        func now(_ metric: Metric, top: Double? = nil) -> GlanceTile.Wave { .history([.metric(metric)], top: top) }
        switch part {
        case .cpu:
            guard let cpu = s.cpu else { return nil }
            let celsius = SensorSummary.value(.cpu, in: s)
            let hot = celsius.map(Warnings.isHot) ?? false
            return make(
                Format.percent(cpu.total), hot ? "CPU sensors at \(t(celsius ?? 0))" : "User \(Format.percent(cpu.user)), system \(Format.percent(cpu.system))",
                now(.cpu, top: 1), warns: hot)
        case .gpu:
            guard let gpu = s.gpu else { return nil }
            let celsius = SensorSummary.value(.gpu, in: s)
            let hot = celsius.map(Warnings.isHot) ?? false
            return make(
                Format.percent(gpu.device), hot ? "GPU sensors at \(t(celsius ?? 0))" : gpu.tiler.map { "Tiler \(Format.percent($0))" } ?? celsius.map(t),
                now(.gpu, top: 1), warns: hot)
        case .memory:
            guard let m = s.memory else { return nil }
            return make(
                Format.bytes(m.used), "Pressure " + (m.pressurePercent.map { "\(Format.percent($0)), " } ?? "") + m.pressure.rawValue, now(.memory, top: 1),
                warns: m.pressure != .normal)
        case .disk:
            guard let root = DriveSummary.main(s) else { return nil }
            let place = (s.disk?.volumes.count ?? 0) > 1 ? "on \(root.name), of" : "of"
            return make(
                Format.diskBytes(root.available), "Free \(place) \(Format.diskBytes(root.total))", now(.diskRead), color: Warnings.color(volume: root),
                warns: Warnings.isNearlyFull(root))
        case .network:
            guard let n = s.network else { return nil }
            return make(
                Format.rate(n.downBytesPerSecond, bits: settings.networkInBits), "Upload \(Format.rate(n.upBytesPerSecond, bits: settings.networkInBits))",
                now(.networkDown))
        case .battery:
            guard let b = s.battery, b.present else { return nil }
            return make(
                Format.percent(b.percent), BatteryStatus.sentence(b), now(.battery, top: 1), color: Warnings.isLow(b) ? Theme.warning : .primary,
                warns: Warnings.isLow(b))
        case .sensors:
            guard let hottest = s.hottest else { return nil }
            return make(
                t(hottest.celsius), "Hottest: \(hottest.name)", now(.temperature, top: Warnings.barScaleCelsius), color: Warnings.color(celsius: hottest.celsius),
                warns: Warnings.isHot(hottest.celsius))
        case .ai: return nil
        }
    }

    private static func fans(_ s: Snapshot) -> GlanceTile? {
        guard let rpm = FanSummary.rpm(s.fans) else { return nil }
        let atMax = Warnings.fansAtMax(s.fans)
        return GlanceTile(
            id: .fans, title: "Fans", value: rpm > 0 ? Format.rpm(rpm) : "Off", valueColor: atMax ? Theme.warning : .primary,
            sub: rpm > 0 ? FanSummary.fraction(s.fans).map { "\(Format.percent($0)) of the maximum" } : nil, icon: .fan, color: Theme.fan, warns: atMax,
            wave: .history(s.fans.map { .item(ItemKey(.fanRPM, id: $0.id)) }, top: s.fans.map(\.maxRPM).max().flatMap { $0 > 0 ? $0 : nil }),
            page: .section(.sensors))
    }

    /// The AI card's first limit; with none on it, the first one reported.
    private static func limits(_ ai: AIUsageService, _ settings: AppSettings) -> GlanceTile? {
        let o = settings.aiUsage
        guard let line = AICardModel(ai: ai, settings: o).entries.first?.line ?? ai.lines.first(where: { $0.limit != nil }) else { return nil }
        let tone = AIMenuBarItem.tone(line, o, warnRed: true, now: Date())
        return GlanceTile(
            id: .part(.ai), title: "AI Usage", value: AIMenuBarItem.valueText(line, o.display),
            valueColor: tone == .warning ? Theme.warning : tone == .caution ? Theme.caution : .primary,
            sub: "\(line.account.provider.name), \(line.metric.title.lowercased())", icon: .ai, color: Theme.ai, warns: tone == .warning,
            wave: line.remainingFraction.map { .level(o.display == .left ? $0 : 1 - $0) }, page: .aiUsage)
    }
}

/// The tiles' grid, on the page and in its Edit.
struct TileGrid<Tiles: View>: View {
    var width: CGFloat
    @ViewBuilder var tiles: Tiles
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: OverviewTiles.columns(width)), spacing: 14) { tiles }
    }
}

/// One tile: its tinted glyph and name, the number, a line about it, and the wave of its last ten
/// minutes along the foot, edge to edge.
struct TileCard: View {
    var tile: GlanceTile
    @State private var hovered = false
    @Environment(Monitor.self) private var monitor

    static let height: CGFloat = 134

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                TintedIcon(icon: tile.warns ? .warning : tile.icon, color: tile.warns ? Theme.warning : tile.color)
                Text(tile.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
            }
            Text(tile.value).font(Theme.display(22)).foregroundStyle(tile.valueColor).lineLimit(1).minimumScaleFactor(0.5).padding(.top, 6)
            Text(tile.sub ?? " ").font(.system(size: 11)).foregroundStyle(Theme.muted).monospacedDigit().lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.top, 12)
        .frame(maxWidth: .infinity, minHeight: Self.height, maxHeight: Self.height, alignment: .topLeading)
        .background(alignment: .bottom) {
            WaveLayers(values: values, back: tile.color.opacity(0.28), front: tile.color).frame(height: 32)
                .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: PageMetrics.cardRadius, bottomTrailingRadius: PageMetrics.cardRadius))
        }
        .paperSheet(Theme.settingsCard, radius: PageMetrics.cardRadius)
        .overlay { if hovered { RoundedRectangle(cornerRadius: PageMetrics.cardRadius).strokeBorder(Theme.rule, lineWidth: 1) } }
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .accessibilityElement(children: .combine)
    }

    private var values: [Double] {
        switch tile.wave {
        case .history(let sources, let top):
            let raw = PageSeries.average(sources.map { monitor.history.series($0, seconds: 600, points: 16) })
            // No maximum of its own: the busiest moment reaches two thirds up, so the wave has room.
            let full = max(top ?? (raw.max() ?? 0) * 1.5, 0.0001)
            return raw.map { ($0 / full).unitClamped }
        case .level(let level): return [level.unitClamped, level.unitClamped]
        case nil: return []
        }
    }
}

// MARK: - Motion

/// Every curve the Heron window moves with, in one place. `on` gives nil under Reduce Motion, so
/// nothing moves (the mockup's `* { transition: none }`).
enum Motion {
    /// The mockup's cubic-bezier(.2, .8, .2, 1): quick out, soft landing.
    static func settle(_ seconds: Double) -> Animation { .timingCurve(0.2, 0.8, 0.2, 1, duration: seconds) }

    /// The sidebar coming and going.
    static let quick = settle(0.35)
    /// A chart's hover readout appearing (tipIn).
    static let tip = settle(0.18)
    static var tipIn: AnyTransition {
        .asymmetric(
            insertion: .opacity.combined(with: .offset(y: 4)).combined(with: .scale(scale: 0.96)), removal: .identity)
    }

    static func on(_ animation: Animation, reduce: Bool) -> Animation? { reduce ? nil : animation }
    /// A change made with `animation`, or at once under Reduce Motion.
    static func perform(_ animation: Animation, reduce: Bool, _ change: () -> Void) { withAnimation(on(animation, reduce: reduce), change) }
}
