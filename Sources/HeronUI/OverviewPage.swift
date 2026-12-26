import AppKit
import HeronCore
import SwiftUI

// The Heron window's Overview page (Main mockup, B8): the Right now hero, the quick column
// (memory pressure, the first AI limit on the card), and At a glance, one tile per section in the
// overview's order with its last minutes drawn under it, with Update every beside the title.

// MARK: - What Right now says

/// The hero's state, a pure function of the readings, the settings and the AI limits (tests
/// check it): the most serious issue `StatusPill.issues` lists, then an AI limit the user picked
/// (`AIPriorityBoard`), else All cool. Every threshold and its words come from `Warnings`.
struct RightNow: Equatable {
    enum Kind: String, CaseIterable {
        case cool, hot, busy, fans, memory, disk, battery, aiLow, aiOut, aiBurn, aiUse
        var isAI: Bool { [.aiLow, .aiOut, .aiBurn, .aiUse].contains(self) }
    }

    /// The hero's history strip: a series from the history, scaled 0...`top`, with the line it
    /// turns at.
    struct Chart: Equatable {
        var source: HistorySource
        var seconds: Int
        var top: Double
        var threshold: Double?
    }

    var kind: Kind
    var title: String
    var line: String
    /// The page a click opens.
    var page: HeronPage
    /// "Also fans near max": every other issue, in order.
    var more: [String] = []
    /// A history strip, or (a reading with no history: the disk, an AI limit) a level now.
    var chart: Chart?
    /// The level now, 0...1, for a state without a history.
    var level: Double?
    /// Where the strip's line sits, 0...1 of its height, for `level`.
    var levelThreshold: Double?
    /// An AI limit's share of its period still to go, 0...1: beside the share left, whether it
    /// will be used up or lost.
    var timeLeft: Double?
    /// "CPU 18% now", the threshold's words, and the span the strip covers.
    var nowLabel: String
    var thresholdLabel: String?
    var span: String

    /// The colours: warm when all is cool, red for the Mac, the AI colour for a limit.
    var tone: HeroTone { kind == .cool ? .warm : kind.isAI ? .ai : .hot }

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    /// Every state that needs a look, in order (the Mac's issues, then an AI limit); all cool
    /// when none does. The hero shows one at a time and pages through the rest.
    @MainActor static func states(_ s: Snapshot, settings: AppSettings, lines: [AILimitLine], showsAI: Bool, now: Date = Date()) -> [RightNow] {
        let unit = settings.temperatureUnit
        func temperature(_ c: Double) -> String { Format.temperature(c, unit: unit) }
        var states: [RightNow] = []
        var seen: [StatusPill.Subject] = []
        let tooHot = "Too hot from \(temperature(Warnings.hotCelsius))"
        let tenMinutes = 600
        for issue in StatusPill.issues(s) where !seen.contains(issue.subject) {
            seen.append(issue.subject)
            switch issue.subject {
            case .hot:
                let cpu = SensorSummary.value(.cpu, in: s), gpu = SensorSummary.value(.gpu, in: s)
                let (name, celsius): (String, Double) =
                    if let cpu, Warnings.isHot(cpu) { ("CPU", cpu) } else if let gpu, Warnings.isHot(gpu) { ("GPU", gpu) } else {
                        ((s.hottest?.name).map { "\($0) at" } ?? "A sensor at", s.hottest?.celsius ?? Warnings.hotCelsius)
                    }
                // A sensor's own name can end in a number ("CPU 67"): "at" keeps it off the reading.
                let fans = FanSummary.fraction(s.fans).map { " · fans at \(Format.percent($0))" } ?? ""
                states.append(
                    RightNow(
                        kind: .hot, title: "Too hot", line: "\(name) \(temperature(celsius)), from \(temperature(Warnings.hotCelsius)) is too hot\(fans)",
                        page: .section(.sensors),
                        chart: Chart(source: .metric(.temperature), seconds: tenMinutes, top: Warnings.barScaleCelsius, threshold: Warnings.hotCelsius),
                        nowLabel: "Hottest \(temperature(s.hottest?.celsius ?? celsius))", thresholdLabel: tooHot, span: "Last 10 min"))
            case .busy:
                let gpuOnly = !Warnings.isBusy(lowestLastMinute: s.cpuLowestLastMinute)
                let name = gpuOnly ? "GPU" : "CPU"
                let load = gpuOnly ? (s.gpu?.device ?? 0) : (s.cpu?.total ?? 0)
                let cores = s.cpu?.cores.count ?? 0
                // A process's share of the whole Mac, as the overview's CPU card says it (never per core).
                let top =
                    gpuOnly || cores == 0
                    ? nil : s.topCPU.first.map { " · \($0.title) is using \(Format.percent(ProcessUsage.cpuShare($0.cpu, cores: cores))) of CPU" }
                states.append(
                    RightNow(
                        kind: .busy, title: "Busy", line: "\(name) \(Format.percent(load)) for the last minute\(top ?? "")",
                        page: .section(gpuOnly ? .gpu : .cpu),
                        chart: Chart(source: .metric(gpuOnly ? .gpu : .cpu), seconds: tenMinutes, top: 1, threshold: Warnings.busyLoad),
                        nowLabel: "\(name) \(Format.percent(load))", thresholdLabel: "Busy from \(Format.percent(Warnings.busyLoad)) for a minute",
                        span: "Last 10 min"))
            case .fans:
                let fraction = FanSummary.fraction(s.fans) ?? 0
                let rpm = FanSummary.rpm(s.fans).map(Format.rpm) ?? ""
                let hottest = s.hottest.map { " · hottest \(temperature($0.celsius))" } ?? ""
                states.append(
                    RightNow(
                        kind: .fans, title: "Fans near max", line: "\(rpm), \(Format.percent(fraction)) of top speed\(hottest)", page: .section(.sensors),
                        chart: s.hottest == nil
                            ? nil : Chart(source: .metric(.temperature), seconds: tenMinutes, top: Warnings.barScaleCelsius, threshold: Warnings.hotCelsius),
                        level: s.hottest == nil ? fraction : nil, levelThreshold: s.hottest == nil ? Warnings.fansNearMax : nil,
                        nowLabel: s.hottest.map { "Hottest \(temperature($0.celsius))" } ?? "Fans \(Format.percent(fraction))",
                        thresholdLabel: s.hottest == nil ? "Near max from \(Format.percent(Warnings.fansNearMax))" : tooHot,
                        span: s.hottest == nil ? "Now" : "Last 10 min"))
            case .memory:
                guard let m = s.memory else { continue }
                let pressure = m.pressurePercent
                states.append(
                    RightNow(
                        kind: .memory, title: m.pressure == .critical ? "Memory pressure critical" : "Memory pressure high",
                        line: (pressure.map { "Pressure \(Format.percent($0)) · " } ?? "") + "\(Format.bytes(m.used)) of \(Format.bytes(m.total)) used",
                        page: .section(.memory),
                        chart: pressure == nil ? nil : Chart(source: .metric(.memoryPressure), seconds: tenMinutes, top: 1, threshold: nil),
                        level: pressure == nil ? m.usedFraction : nil,
                        nowLabel: pressure.map { "Pressure \(Format.percent($0))" } ?? "Used \(Format.percent(m.usedFraction))",
                        span: pressure == nil ? "Now" : "Last 10 min"))
            case .disk:
                guard let root = s.rootVolume else { continue }
                states.append(
                    RightNow(
                        kind: .disk, title: "Disk nearly full", line: "\(root.name) · \(Format.diskBytes(root.available)) free of \(Format.diskBytes(root.total))",
                        page: .section(.disk), level: root.usedFraction, levelThreshold: Warnings.nearlyFullFraction(total: root.total),
                        nowLabel: "Used \(Format.percent(root.usedFraction))", thresholdLabel: "Nearly full under \(Format.diskBytes(Warnings.nearlyFullBytes)) free",
                        span: "Now"))
            case .battery:
                guard let b = s.battery else { continue }
                states.append(
                    RightNow(
                        kind: .battery, title: "Low battery", line: "\(Format.percent(b.percent)) · not plugged in", page: .section(.battery),
                        chart: Chart(source: .metric(.battery), seconds: 3 * 3600, top: 1, threshold: Warnings.lowBattery),
                        nowLabel: "Charge \(Format.percent(b.percent))", thresholdLabel: "Low under \(Format.percent(Warnings.lowBattery))", span: "Last 3 hours"))
            }
        }
        if showsAI, let ai = aiState(lines, settings: settings, now: now) { states.append(ai) }
        guard !states.isEmpty else { return [cool(s, settings: settings)] }
        // Each state lists the others as its "Also …" pills, in order.
        return states.indices.map { i in
            var state = states[i]
            state.more = states.indices.filter { $0 != i }.map { states[$0].also }
            return state
        }
    }

    /// The state the hero leads with: the first of `states`.
    @MainActor static func make(_ s: Snapshot, settings: AppSettings, lines: [AILimitLine], showsAI: Bool, now: Date = Date()) -> RightNow {
        states(s, settings: settings, lines: lines, showsAI: showsAI, now: now)[0]
    }

    /// "Also fans near max", "Also Claude running low": a provider keeps its capital.
    var also: String {
        let lowered = kind.isAI && kind != .aiBurn && kind != .aiUse ? title : title.prefix(1).lowercased() + title.dropFirst()
        return "Also \(lowered)"
    }

    @MainActor static func cool(_ s: Snapshot, settings: AppSettings) -> RightNow {
        var parts: [String] = []
        if let cpu = s.cpu { parts.append("CPU \(Format.percent(cpu.total))") }
        if let hottest = s.hottest { parts.append(Format.temperature(hottest.celsius, unit: settings.temperatureUnit)) }
        if let state = FanSummary.state(s.fans) { parts.append("fans \(state.rawValue.lowercased())") }
        parts.append("nothing needs you")
        return RightNow(
            kind: .cool, title: "All cool", line: parts.joined(separator: " · "), page: .section(.cpu),
            chart: s.cpu == nil ? nil : Chart(source: .metric(.cpu), seconds: 600, top: 1, threshold: nil),
            nowLabel: s.cpu.map { "CPU \(Format.percent($0.total))" } ?? "", span: "Last 10 min")
    }

    /// The picked AI limit that needs a look: running out (critical or used up, low, burning fast), else one to
    /// use before it resets.
    @MainActor static func aiState(_ lines: [AILimitLine], settings: AppSettings, now: Date) -> RightNow? {
        let o = settings.aiUsage
        let board = AIPriorityBoard(lines: lines, options: o.boardOptions, now: now)
        guard let entry = board.runningOut.first ?? board.usedUp.first ?? board.useItOrLoseIt.first, let reason = entry.reason else { return nil }
        let line = entry.line
        let provider = line.account.provider.name
        let metric = line.metric.title
        let left = line.remainingFraction ?? 0
        let reset = AIDuration.reset(line.resetsAt, absolute: true, now: now).map { " · resets \($0)" } ?? ""
        let leftText = "\(Format.percent(left)) left"
        let t = o.thresholds
        let timeLeft = line.resetsAt.flatMap { r in line.period.map { p in min(1, max(0, r.timeIntervalSince(now) / max(p, 1))) } }
        func state(_ kind: Kind, _ title: String, _ text: String, threshold: Double?, label: String?) -> RightNow {
            RightNow(
                kind: kind, title: title, line: text, page: .pane(.aiUsage), level: left, levelThreshold: threshold,
                timeLeft: timeLeft, nowLabel: "\(provider) \(metric.lowercased()) \(leftText)", thresholdLabel: label, span: "Now")
        }
        switch reason {
        case .low(let severity, _, _):
            let critical = severity == .critical
            return state(
                critical ? .aiOut : .aiLow, "\(provider) \(critical ? "nearly out" : "running low")", "\(metric) · \(leftText)\(reset)",
                threshold: Double(critical ? t.critical : t.warning) / 100, label: critical ? "Critical level" : "Warning level")
        case .usedUp:
            return state(.aiOut, "\(provider) is out", "\(metric) · used up\(reset)", threshold: Double(t.critical) / 100, label: "Critical level")
        case .burningFast(let runway):
            let out = AIDuration.text(seconds: runway, now: now).map { "would run out in \($0)" } ?? "would run out"
            return state(.aiBurn, "Burning fast", "\(provider) \(metric.lowercased()) \(out), before it resets", threshold: nil, label: nil)
        case .useItOrLoseIt:
            return state(.aiUse, "Use it or lose it", "\(provider) \(metric.lowercased()) · \(leftText)\(reset)", threshold: nil, label: nil)
        }
    }
}

/// The hero's colours (`Theme.Palette.hero*`): its ground, the sheet tilted behind it, the wave,
/// the line and the ink of its labels.
struct HeroTone: Equatable {
    var ground: Color, back: Color, wave: Color, line: Color, label: Color

    init(_ p: Theme.Palette.Hero) {
        ground = Theme.dynamic(p.ground); back = Theme.dynamic(p.back); wave = Theme.dynamic(p.wave); line = Theme.dynamic(p.line); label = Theme.dynamic(p.label)
    }

    static let warm = HeroTone(Theme.Palette.heroWarm)
    static let hot = HeroTone(Theme.Palette.heroHot)
    static let ai = HeroTone(Theme.Palette.heroAI)
}

/// One card of the hero's deck, at a place in the shuffle.
struct DeckCard: ViewModifier {
    var x: CGFloat = 0, y: CGFloat = 0, angle: Double = 0, scale: CGFloat = 1, opacity: Double = 1

    func body(content: Content) -> some View {
        content.scaleEffect(scale).rotationEffect(.degrees(angle)).offset(x: x, y: y).opacity(opacity)
    }
}

// MARK: - The page

/// Overview: Right now and the quick column, then At a glance; or, with Edit, the tiles to arrange.
public struct HeronOverviewPage: View {
    /// Opens another page of the window (a click on the hero, a card or a tile).
    var open: (HeronPage) -> Void = { _ in }
    /// Opens a section's page with its options (Edit).
    var options: (OverviewPart) -> Void = { _ in }
    /// The page is being edited: its tiles are put in order and hidden here (`OverviewEditor`).
    @Binding var editing: Bool
    /// Readings to draw instead of the monitor's latest (heron-snap), and what starts hovered.
    var snapshot: Snapshot?
    var heroHovered = false
    var hoveredTile: String?
    public init(
        open: @escaping (HeronPage) -> Void = { _ in }, options: @escaping (OverviewPart) -> Void = { _ in }, editing: Binding<Bool> = .constant(false),
        snapshot: Snapshot? = nil, heroHovered: Bool = false, hoveredTile: String? = nil,
        heroPage: Int = 0
    ) {
        self.open = open; self.options = options; _editing = editing; self.snapshot = snapshot; self.heroHovered = heroHovered; self.hoveredTile = hoveredTile
        _shownIndex = State(initialValue: heroPage)
    }
    @Environment(Monitor.self) private var monitor
    @Environment(AppSettings.self) private var settings
    @Environment(AIUsageService.self) private var ai: AIUsageService?

    /// The page's width, as laid out: the side column moves under the hero when they do not fit
    /// side by side.
    @State private var width: CGFloat = 0
    /// The state the hero shows when several need a look: kept by kind, so a new issue ahead of
    /// it does not swap the card under the pointer; gone, the hero falls back to the first.
    @State private var shown: RightNow.Kind?
    /// heron-snap's starting page, used until a page is picked.
    @State private var shownIndex: Int
    /// The way the last switch went, for the slide: forward comes in from the right.
    @State private var forward = true
    /// The states' kinds as last drawn, for a swipe (it steps from the one shown).
    @State private var kinds: [RightNow.Kind] = []
    /// The pointer over the hero: a card that slides in under it starts hovered.
    @State private var overHero = false
    @State private var swipe = SwipeTracker()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Hero and side column side by side from this width of the page's content; under it, the
    /// side cards go in a row under the hero.
    static let sideBySide: CGFloat = 820
    /// The side column's width beside the hero: its hover list needs room beside the numbers.
    static let sideWidth: CGFloat = 300

    public var body: some View {
        let s = snapshot ?? monitor.snapshot
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                PageHeading(label: SystemInfo.friendlyName, title: editing ? "Edit overview" : "Overview") {
                    HStack(spacing: 10) {
                        if editing {
                            Button("Restore defaults") { settings.restoreOverviewDefaults() }
                                .help("Puts the tiles, their order and options back as Heron ships them")
                            Button("Done") { editing = false }.buttonStyle(PaperButtonStyle(primary: true))
                        } else {
                            Button("Edit") { editing = true }.help("Choose the tiles and their order, here and in the menu bar")
                        }
                    }
                    .buttonStyle(PaperButtonStyle())
                    .fixedSize()
                }
                if editing { OverviewEditor(snapshot: s, width: width, options: options) } else { page(s) }
            }
            .padding(.horizontal, 30).padding(.vertical, 26)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .onGeometryChange(for: CGFloat.self) {
                $0.size.width - 60
            } action: {
                width = $0
            }
        }
    }

    /// Right now and the quick cards, then the tiles.
    private func page(_ s: Snapshot) -> some View {
        let showsAI = !settings.hiddenSections.contains(.ai) && (ai.map(AIMenuBarItem.hasSource) ?? false)
        let states = RightNow.states(s, settings: settings, lines: AICardModel.picked(ai?.lines ?? [], settings.aiUsage), showsAI: showsAI)
        let index = shown.flatMap { kind in states.firstIndex { $0.kind == kind } } ?? min(shownIndex, states.count - 1)
        let state = states[index]
        let wide = width >= Self.sideBySide
        return VStack(alignment: .leading, spacing: 24) {
            let pager = states.count > 1 ? RightNowHero.Pager(index: index, count: states.count, titles: states.map(\.title)) { show($0) } : nil
            // The hero lays out at one height for every state (two lines kept for its words,
            // one row for the others), so it never jumps when it pages or a state comes or goes.
            // Several states make a deck: the next ones lie behind the front card, each in its
            // own tone (the next one in its wave colour, so the deck reads as cards), and paging shuffles the front card to the back.
            let behind = (1..<min(states.count, 3)).map { states[(index + $0) % states.count] }
            let hero = ZStack {
                RightNowHero(state: state, hovered: heroHovered || overHero, pager: pager) { open(state.page) }
                    .id(state.kind)
                    .zIndex(1)
                    .transition(Motion.heroPageTransition(forward: forward, reduce: reduceMotion))
            }
            .background {
                ZStack {
                    ForEach(Array(behind.enumerated().reversed()), id: \.element.kind) { depth, card in
                        RoundedRectangle(cornerRadius: Paper.radius).fill(depth == 0 ? card.tone.wave : card.tone.back).paperShadow()
                            .rotationEffect(.degrees(depth == 0 ? 1.6 : -1.4))
                            .offset(x: depth == 0 ? -7 : 6, y: depth == 0 ? 9 : 14)
                    }
                }
                .animation(Motion.on(Motion.heroPage, reduce: reduceMotion), value: behind.map(\.kind))
            }
            .onHover { inside in
                overHero = inside
                // A sideways swipe pages only while the pointer is over the hero.
                if inside { swipe.start { show(currentIndex + $0) } } else { swipe.stop() }
            }
            .onDisappear { swipe.stop() }
            .onChange(of: states.map(\.kind), initial: true) { _, now in kinds = now }
            .opacity(s.awaitingReadings ? 0 : 1)
            .frame(maxWidth: .infinity)
            if wide {
                HStack(alignment: .top, spacing: 18) {
                    hero.layoutPriority(3)
                    VStack(spacing: 18) { quickCards(s, showsAI: showsAI) }.frame(width: Self.sideWidth)
                }
            } else {
                hero
                HStack(alignment: .top, spacing: 18) { quickCards(s, showsAI: showsAI) }.fixedSize(horizontal: false, vertical: true)
            }
            AtAGlance(snapshot: s, open: open, hovered: hoveredTile, width: width)
        }
    }

    /// The index of the state shown, among the kinds last drawn.
    private var currentIndex: Int {
        shown.flatMap { kind in kinds.firstIndex(of: kind) } ?? min(shownIndex, max(0, kinds.count - 1))
    }

    /// Moves the hero to the state at `to`, sliding the way it goes; past either end it wraps round.
    private func show(_ to: Int) {
        let from = currentIndex
        guard kinds.count > 1 else { return }
        // The deck loops: past the last card is the first again, still shuffling forward.
        let target = (to % kinds.count + kinds.count) % kinds.count
        guard target != from else { return }
        forward = to == from + 1 || to == from - 1 ? to > from : target > from
        Motion.perform(Motion.heroPage, reduce: reduceMotion) { shown = kinds[target] }
    }

    @ViewBuilder private func quickCards(_ s: Snapshot, showsAI: Bool) -> some View {
        if let memory = s.memory { MemoryQuickCard(memory: memory) { open(.section(.memory)) } }
        if showsAI, let ai { AIQuickCard(ai: ai) { open(.pane(.aiUsage)) } }
    }
}

/// Right now: the state in big type on its tinted sheet, a wave of its history full-bleed along
/// the foot with the now, threshold and span pills; hovered, the wave settles into a chart strip
/// (smooth line over a fading fill, the threshold dashed with its words, a dot at now). A
/// reading with no history draws its level now instead.
struct RightNowHero: View {
    /// Several states at once: which one shows, and the way to another (the arrows, a dot, a
    /// sideways swipe on the trackpad or Magic Mouse).
    struct Pager {
        var index: Int
        var count: Int
        var titles: [String]
        var go: (Int) -> Void
    }

    var state: RightNow
    var pager: Pager?
    var action: () -> Void
    @State private var hovered: Bool
    @Environment(Monitor.self) private var monitor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(state: RightNow, hovered: Bool = false, pager: Pager? = nil, action: @escaping () -> Void) {
        self.state = state; self.pager = pager; self.action = action; _hovered = State(initialValue: hovered)
    }

    /// The strip's values, 0...1 of its height: the history scaled to its top, or the level now.
    static let points = 24
    /// The height of the row of other states, kept when there are none.
    static let pillRow: CGFloat = 24

    var body: some View {
        let tone = state.tone
        let values = strip
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center) {
                    Text("RIGHT NOW").font(.system(size: 11, weight: .semibold)).tracking(11 * Paper.labelTracking).foregroundStyle(tone.label)
                    Spacer(minLength: 8)
                    if let pager { pagerControl(pager, tone: tone) }
                }
                .frame(minHeight: 16)
                Text(state.title).font(Theme.display(46)).lineLimit(1).minimumScaleFactor(0.5).foregroundStyle(Color.primary)
                Text(state.line).font(.system(size: 15)).foregroundStyle(Color.primary)
                    .lineLimit(2, reservesSpace: true).minimumScaleFactor(0.85)
                // The other states: one row, kept even when there are none, so every state is the
                // same height. Too many for the row: the first few and "+n more".
                ViewThatFits(in: .horizontal) {
                    ForEach(Array(stride(from: state.more.count, through: 1, by: -1)), id: \.self) { shown in
                        HStack(spacing: 6) {
                            ForEach(state.more.prefix(shown), id: \.self) { pill($0, ink: tone.label, fill: Theme.sheet.opacity(0.8)) }
                            if shown < state.more.count { pill("+\(state.more.count - shown) more", ink: tone.label, fill: Theme.sheet.opacity(0.8)) }
                        }
                        .fixedSize()
                    }
                }
                .frame(maxWidth: .infinity, minHeight: Self.pillRow, alignment: .leading)
                .padding(.top, 8)
                Spacer(minLength: 18)
                // Hovered: the now and span over the strip, once the morph has settled (.hf).
                HStack {
                    Text(state.nowLabel + " now").foregroundStyle(Color.primary)
                    Spacer(minLength: 8)
                    // A level has no span: it is the reading now, not a time line.
                    if state.chart != nil { Text(state.span).foregroundStyle(tone.label) }
                }
                .font(.system(size: 12, weight: .semibold))
                .opacity(hovered ? 1 : 0)
                .animation(Motion.on(hovered ? Motion.footIn : Motion.footOut, reduce: reduceMotion), value: hovered)
                .accessibilityHidden(!hovered)
                .frame(height: 16)
                // The strip grows from the wave's full bleed in to the hero's margins (.hm).
                Group {
                    if state.chart == nil, let level = state.level {
                        // No history (the disk, an AI limit, fans without a sensor): a meter of the
                        // level now, never a flat line drawn as if it were a time line.
                        HeroLevelMeter(
                            level: level, threshold: state.levelThreshold, thresholdLabel: state.thresholdLabel, timeLeft: state.timeLeft,
                            hovered: hovered, tone: tone)
                    } else {
                        HeroStrip(values: values.values, threshold: values.threshold, thresholdLabel: state.thresholdLabel, hovered: hovered, tone: tone, ago: ago)
                    }
                }
                .frame(height: 110)
                .padding(.horizontal, hovered ? 0 : -26)
                .animation(Motion.on(Motion.morph, reduce: reduceMotion), value: hovered)
                .padding(.bottom, 21)
            }
            .padding(.horizontal, 26).padding(.top, 22)
            .frame(maxWidth: .infinity, minHeight: 300, alignment: .topLeading)
            .overlay(alignment: .bottomLeading) {
                // At rest: the pills on the wave.
                // Wrapped, never elided ("Busy from 90% fo…"): a second row sits higher on the wave.
                WrapLayout(spacing: 6) {
                    pill(state.nowLabel + " now", ink: .primary, fill: Theme.sheet)
                    if let t = state.thresholdLabel { pill(t, ink: tone.label, fill: Theme.sheet) }
                    // A level now ("… left now") needs no "Now" beside it.
                    if state.chart != nil { pill(state.span, ink: Theme.muted, fill: Theme.sheet) }
                }
                .padding(.horizontal, 26).padding(.bottom, 18)
                .opacity(hovered ? 0 : 1)
                .animation(Motion.on(Motion.restOut, reduce: reduceMotion), value: hovered)
                .accessibilityHidden(hovered)
                .zIndex(2)
            }
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: Paper.radius).fill(tone.ground).paperShadow()
                    // At rest: the wave, solid, full-bleed along the foot.
                    HeroWave(values: values.values).fill(tone.wave)
                        .frame(height: 160).frame(maxHeight: .infinity, alignment: .bottom)
                        .clipShape(RoundedRectangle(cornerRadius: Paper.radius))
                        .opacity(hovered ? 0 : 1)
                        .animation(Motion.on(Motion.heroFill, reduce: reduceMotion), value: hovered)
                }
            }
            .clipShape(Rectangle().inset(by: -40))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            // Each part carries its own curve and delay (Motion); none under Reduce Motion.
            hovered = inside
        }
        .accessibilityLabel("Right now: \(state.title). \(state.line)")
        .accessibilityHint("Opens its page")
        .accessibilityAdjustableAction { direction in
            guard let pager else { return }
            pager.go(pager.index + (direction == .increment ? 1 : -1))
        }
    }

    /// ‹ ● ○ ○ ›: the arrows step, a dot jumps; the arrows loop round the deck.
    private func pagerControl(_ pager: Pager, tone: HeroTone) -> some View {
        HStack(spacing: 6) {
            pagerArrow(.chevronLeft, label: "Previous", tone: tone) { pager.go(pager.index - 1) }
            ForEach(0..<pager.count, id: \.self) { i in
                Button {
                    pager.go(i)
                } label: {
                    Circle().fill(i == pager.index ? tone.label : tone.label.opacity(0.35))
                        .frame(width: i == pager.index ? 8 : 6, height: i == pager.index ? 8 : 6)
                        .frame(width: 14, height: 22).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(pager.titles[i])
                .accessibilityLabel("\(pager.titles[i]), \(i + 1) of \(pager.count)")
            }
            pagerArrow(.chevronRight, label: "Next", tone: tone) { pager.go(pager.index + 1) }
        }
        .animation(Motion.on(Motion.heroPage, reduce: reduceMotion), value: pager.index)
    }

    private func pagerArrow(_ icon: HeronIcon, label: String, tone: HeroTone, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HeronIconView(icon, size: 12, weight: 2.4).foregroundStyle(tone.label)
                .frame(width: 22, height: 22).background(Theme.sheet.opacity(0.8), in: Circle()).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func pill(_ text: String, ink: Color, fill: Color) -> some View {
        Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(ink).lineLimit(1)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(fill, in: RoundedRectangle(cornerRadius: 3))
    }

    /// The left end's time: "10 min ago", "3 h ago"; nothing for a level now.
    private var ago: String? {
        guard let chart = state.chart else { return nil }
        return AppSettings.GraphRange(rawValue: chart.seconds).map { HistoryView.ago($0) }
            ?? (chart.seconds >= 3600 ? "\(chart.seconds / 3600) h ago" : "\(chart.seconds / 60) min ago")
    }

    private var strip: (values: [Double], threshold: Double?) {
        if let chart = state.chart {
            let raw = monitor.history.series(chart.source, seconds: chart.seconds, points: Self.points)
            let top = max(chart.top, 0.0001)
            return (raw.map { min(1, max(0, $0 / top)) }, chart.threshold.map { $0 / top })
        }
        guard let level = state.level else { return ([], nil) }
        return (Array(repeating: min(1, max(0, level)), count: 2), state.levelThreshold)
    }
}

/// The hero's meter, hovered, for a reading with no history: the level as a filled bar from 0 to
/// 100%, its warning level a dashed tick, and for an AI limit the time left in its period a solid
/// tick ("Time left 12%"): a share left past that tick will not be used up before the reset.
struct HeroLevelMeter: View {
    var level: Double
    var threshold: Double?
    var thresholdLabel: String?
    var timeLeft: Double?
    var hovered: Bool
    var tone: HeroTone
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let barY = geo.size.height / 2 - 7
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 3).fill(tone.wave.opacity(0.3)).frame(width: w, height: 14).offset(y: barY)
                RoundedRectangle(cornerRadius: 3).fill(tone.line).frame(width: w * CGFloat(min(1, max(0, level))), height: 14).offset(y: barY)
                if let threshold {
                    let x = w * CGFloat(min(1, max(0, threshold)))
                    Path { p in
                        p.move(to: CGPoint(x: x, y: barY - 12)); p.addLine(to: CGPoint(x: x, y: barY + 20))
                    }
                    .stroke(tone.label, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    if let thresholdLabel {
                        Self.tickLabel(Text(thresholdLabel).foregroundStyle(tone.label), at: x, width: w).offset(y: barY - 30)
                    }
                }
                if let timeLeft {
                    let x = w * CGFloat(timeLeft)
                    Path { p in
                        p.move(to: CGPoint(x: x, y: barY - 6)); p.addLine(to: CGPoint(x: x, y: barY + 20))
                    }
                    .stroke(Color.primary, lineWidth: 2)
                    Self.tickLabel(Text("Time left \(Format.percent(timeLeft))").foregroundStyle(Color.primary), at: x, width: w).offset(y: barY + 24)
                }
                Text("0%").position(x: 10, y: barY + 32).opacity(timeLeft == nil ? 1 : 0)
                Text("100%").position(x: w - 16, y: barY + 32)
            }
            .font(.system(size: 11)).foregroundStyle(Theme.muted).monospacedDigit()
        }
        .opacity(hovered ? 1 : 0)
        .animation(Motion.on(Motion.heroGraph, reduce: reduceMotion), value: hovered)
        .accessibilityHidden(true)
    }

    /// A tick's words inside the meter's width: starting at the tick on its left half, ending at
    /// it on its right half (centred on it, "Nearly full under 10 GB free" ran past the edge).
    static func tickLabel(_ text: Text, at x: CGFloat, width: CGFloat) -> some View {
        let right = x > width / 2
        return text.font(.system(size: 11, weight: .semibold)).lineLimit(1).fixedSize()
            .frame(width: right ? x + 4 : width - x + 4, alignment: right ? .trailing : .leading)
            .offset(x: right ? 0 : x - 4)
    }
}

/// The hero's resting wave: the strip's curve over the full width, filled down to the foot.
struct HeroWave: Shape {
    var values: [Double]

    static func area(_ curve: Path, _ size: CGSize) -> Path {
        var area = curve
        guard !curve.isEmpty else { return area }
        area.addLine(to: CGPoint(x: size.width, y: size.height))
        area.addLine(to: CGPoint(x: 0, y: size.height))
        area.closeSubpath()
        return area
    }

    func path(in rect: CGRect) -> Path {
        // The curve sits in the wave's top 70%, so the lowest value still leaves a band of colour.
        let curve = HeroStrip.curve(values, in: CGSize(width: rect.width, height: rect.height * 0.7))
        return Self.area(curve, rect.size)
    }
}

/// The hero's chart strip, hovered: the line over a fading fill, the threshold, the dot at now.
struct HeroStrip: View {
    var values: [Double]
    var threshold: Double?
    var thresholdLabel: String?
    var hovered: Bool
    var tone: HeroTone
    var ago: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Height of the drawing area's top and foot, 0...1 maps between them.
    nonisolated static func y(_ v: Double, height h: CGFloat) -> CGFloat { h - 8 - CGFloat(v) * (h - 16) }

    /// A smooth line through the points (Catmull-Rom as Bézier curves).
    nonisolated static func curve(_ values: [Double], in size: CGSize) -> Path {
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

    /// The threshold label's top: on the side of the dashed line away from the curve under it
    /// (the label's first 40% of the width), so the curve never runs through the words.
    static func labelY(threshold ty: CGFloat, values: [Double], height: CGFloat) -> CGFloat {
        let lead = values.prefix(max(1, values.count * 2 / 5))
        let curveY = lead.isEmpty ? height : lead.map { y($0, height: height) }.reduce(0, +) / CGFloat(lead.count)
        let below = ty + 4, above = ty - 16
        // The curve above the line (a smaller y), or no room above: the label goes under it.
        return curveY < ty + 2 || above < 0 ? min(below, height - 14) : above
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let line = Self.curve(values, in: size)
            let area = HeroWave.area(line, size)
            ZStack(alignment: .topLeading) {
                if values.count > 1 {
                    area.fill(LinearGradient(colors: [tone.wave.opacity(0.35), tone.wave.opacity(0)], startPoint: .top, endPoint: .bottom))
                        .opacity(hovered ? 1 : 0).animation(Motion.on(Motion.heroGraph, reduce: reduceMotion), value: hovered)
                    if let threshold {
                        let ty = Self.y(threshold, height: size.height)
                        Path { p in
                            p.move(to: CGPoint(x: 0, y: ty)); p.addLine(to: CGPoint(x: size.width, y: ty))
                        }
                        .stroke(tone.line, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                        .opacity(hovered ? 1 : 0).animation(Motion.on(Motion.heroGraph, reduce: reduceMotion), value: hovered)
                        if let thresholdLabel {
                            Text(thresholdLabel).font(.system(size: 11, weight: .semibold)).foregroundStyle(tone.label).lineLimit(1)
                                .offset(x: 8, y: Self.labelY(threshold: ty, values: values, height: size.height)).opacity(hovered ? 1 : 0)
                                .animation(Motion.on(Motion.heroLabels, reduce: reduceMotion), value: hovered)
                        }
                    }
                    line.stroke(tone.line, style: StrokeStyle(lineWidth: 2.5, lineJoin: .round)).opacity(hovered ? 1 : 0)
                        .animation(Motion.on(Motion.heroGraph, reduce: reduceMotion), value: hovered)
                    Circle().fill(tone.line).frame(width: 10, height: 10)
                        .overlay(Circle().strokeBorder(Theme.sheet, lineWidth: 3).padding(-3))
                        .position(x: size.width, y: Self.y(values.last ?? 0, height: size.height))
                        .opacity(hovered ? 1 : 0).animation(Motion.on(Motion.heroGraph, reduce: reduceMotion), value: hovered)
                    HStack {
                        Text(ago ?? "")
                        Spacer()
                        Text("Now")
                    }
                    .font(.system(size: 11)).foregroundStyle(Theme.muted)
                    .offset(y: size.height + 6)
                    .opacity(hovered && ago != nil ? 1 : 0).animation(Motion.on(Motion.heroLabels, reduce: reduceMotion), value: hovered)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - The quick column

/// A sheet in the quick column: its label, the big number, a note; hovered, the text shrinks
/// and its parts slide in at the right.
private struct QuickCard<Extra: View>: View {
    var label: String
    var value: String
    var unit: String?
    var note: String?
    var parts: [(String, String)]
    var action: () -> Void
    @ViewBuilder var extra: (Bool) -> Extra
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(label.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(11 * Paper.labelTracking).foregroundStyle(Theme.muted).lineLimit(1)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(value).font(Theme.display(30)).lineLimit(1).minimumScaleFactor(0.6)
                        if let unit {
                            Text(unit).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.7)
                        }
                    }
                    if let note { Text(note).font(.system(size: 13)).foregroundStyle(Theme.muted).lineLimit(2) }
                }
                // The hover list takes the right 100 pt: the numbers keep clear of it, never under it.
                .padding(.trailing, hovered && !parts.isEmpty ? 100 : 0)
                .scaleEffect(hovered && !parts.isEmpty ? 0.88 : 1, anchor: .topLeading)
                .animation(Motion.on(Motion.quick, reduce: reduceMotion), value: hovered)
                // The bar narrows to make room for the parts (.cb).
                extra(hovered && !parts.isEmpty)
                    .animation(Motion.on(Motion.quick, reduce: reduceMotion), value: hovered)
            }
            // Side by side under the hero, both cards take the taller one's height.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .overlay(alignment: .trailing) {
                if !parts.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(parts, id: \.0) { part in
                            VStack(alignment: .leading, spacing: 0) {
                                Text(part.0).font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1)
                                Text(part.1).font(.system(size: 12, weight: .bold)).lineLimit(1)
                            }
                        }
                    }
                    .frame(width: 90, alignment: .leading)
                    .offset(x: hovered ? 0 : 8)
                    .animation(Motion.on(Motion.quick, reduce: reduceMotion), value: hovered)
                    .opacity(hovered ? 1 : 0)
                    .animation(Motion.on(Motion.fade, reduce: reduceMotion), value: hovered)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            .paperSheet(Theme.sheet)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in hovered = inside }
        .accessibilityElement(children: .combine)
    }
}

/// Memory pressure, with the parts of memory on hover.
struct MemoryQuickCard: View {
    var memory: MemoryReading
    var action: () -> Void

    var body: some View {
        let pressure = memory.pressurePercent
        QuickCard(
            label: "Memory pressure", value: pressure.map(Format.percent) ?? memory.pressure.rawValue.capitalized,
            unit: "\(Format.bytes(memory.used)) of \(Format.bytes(memory.total))", note: nil,
            parts: [
                ("App memory", Format.bytes(memory.app)), ("Wired + compressed", Format.bytes(memory.wired + memory.compressed)),
                ("Free", Format.bytes(memory.free)),
            ], action: action
        ) { narrow in
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    PaperWell(radius: 2)
                    RoundedRectangle(cornerRadius: 2).fill(pressureColor(memory.pressure))
                        .frame(width: geo.size.width * CGFloat(min(1, max(0, pressure ?? memory.usedFraction))))
                }
                .frame(width: geo.size.width * (narrow ? 0.58 : 1))
            }
            .frame(height: 10)
        }
    }
}

/// The first AI limit on the card (`AICardModel`'s first), with the next ones on hover.
struct AIQuickCard: View {
    var ai: AIUsageService
    var action: () -> Void
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let o = settings.aiUsage
        let model = AICardModel(ai: ai, settings: o)
        let lead = model.entries.first ?? ai.lines.first { $0.limit != nil }.map { AIPriorityBoard.Entry(line: $0, reason: nil) }
        if let lead {
            let line = lead.line
            let others = model.entries.dropFirst().prefix(3).map { e in
                ("\(e.line.account.provider.name) \(e.line.metric.title.lowercased())", AIMenuBarItem.valueText(e.line, o.display))
            }
            let reset = AIDuration.reset(line.resetsAt, absolute: true).map { "Resets \($0)" }
            QuickCard(
                label: "\(line.account.provider.name) · \(line.metric.title.lowercased())", value: AIMenuBarItem.valueText(line, o.display), unit: nil,
                note: [reset, lead.note()].compactMap { $0 }.joined(separator: " · "), parts: Array(others), action: action
            ) { _ in EmptyView() }
        }
    }
}

// MARK: - At a glance

/// The tiles: the overview's sections in its order (hidden ones left out, AI usage in the quick
/// column), then Fans; each opens its page. Update every beside the title (D4).
struct AtAGlance: View {
    var snapshot: Snapshot
    var open: (HeronPage) -> Void
    var hovered: String?
    /// The page's content width; 0 before it is measured.
    var width: CGFloat = 0
    @Environment(AppSettings.self) private var settings

    /// Tiles a row: four on a wide page, three at the window's smallest, two below that.
    static func columns(_ width: CGFloat) -> Int {
        if width == 0 || width >= 900 { return 4 }
        return width >= 560 ? 3 : 2
    }

    /// A tile: what it shows and where it opens.
    struct Tile: Identifiable {
        var id: String
        var title: String
        var value: String
        var valueColor: Color = .primary
        var sub: String?
        var icon: HeronIcon
        var fill: UInt32
        var spark: HistorySource?
        var fixedMax: Double?
        var page: HeronPage
    }

    /// The tiles this Mac has readings for, in the overview's order, Fans last.
    @MainActor static func tiles(_ s: Snapshot, _ settings: AppSettings) -> [Tile] {
        settings.overviewOrder.filter { !settings.hiddenSections.contains($0) }.compactMap { tile($0, s, settings) } + [fansTile(s)].compactMap { $0 }
    }

    /// One section's tile, shown or hidden; nil without a reading, and for AI usage (it is in the
    /// quick column).
    @MainActor static func tile(_ part: OverviewPart, _ s: Snapshot, _ settings: AppSettings) -> Tile? {
        let unit = settings.temperatureUnit
        func t(_ c: Double) -> String { Format.temperature(c, unit: unit) }
        switch part {
        case .cpu:
            guard let cpu = s.cpu else { return nil }
            let parts = [cpu.cores.isEmpty ? nil : "\(cpu.cores.count) cores", SensorSummary.value(.cpu, in: s).map(t)].compactMap { $0 }
            return Tile(
                id: "cpu", title: "Processor", value: Format.percent(cpu.total), sub: parts.joined(separator: " · "), icon: .cpu, fill: Theme.Palette.cpu.light,
                spark: .metric(.cpu), fixedMax: 1, page: .section(.cpu))
        case .gpu:
            guard let gpu = s.gpu else { return nil }
            let parts = [gpu.tiler.map { "Tiler \(Format.percent($0))" }, SensorSummary.value(.gpu, in: s).map(t)].compactMap { $0 }
            return Tile(
                id: "gpu", title: "Graphics", value: Format.percent(gpu.device), sub: parts.joined(separator: " · "), icon: .gpu, fill: Theme.Palette.gpu.light,
                spark: .metric(.gpu), fixedMax: 1, page: .section(.gpu))
        case .memory:
            guard let m = s.memory else { return nil }
            return Tile(
                id: "memory", title: "Memory", value: Format.bytes(m.used),
                sub: m.pressurePercent.map { "Pressure \(Format.percent($0))" } ?? "Pressure \(m.pressure.rawValue)", icon: .memory,
                fill: Theme.Palette.memory.light, spark: .metric(.memory), fixedMax: 1, page: .section(.memory))
        case .disk:
            guard let root = s.rootVolume else { return nil }
            let count = s.disk?.volumes.count ?? 1
            return Tile(
                id: "disk", title: "Storage", value: Format.diskBytes(root.available), valueColor: Warnings.color(volume: root),
                sub: "Free of \(Format.diskBytes(root.total))" + (count > 1 ? " · \(count) volumes" : ""), icon: .disk, fill: Theme.Palette.upload.light,
                spark: .metric(.diskRead), page: .section(.disk))
        case .network:
            guard let n = s.network else { return nil }
            return Tile(
                id: "network", title: "Network", value: Format.rate(n.downBytesPerSecond, bits: settings.networkInBits),
                sub: "↑ \(Format.rate(n.upBytesPerSecond, bits: settings.networkInBits))", icon: .network, fill: Theme.Palette.network.light,
                spark: .metric(.networkDown), page: .section(.network))
        case .battery:
            guard let b = s.battery, b.present else { return nil }
            let parts = [b.chargeLimit.map { "Limit \(Format.percent($0))" }, b.maxCapacityFraction.map { "health \(Format.percent($0))" }].compactMap { $0 }
            return Tile(
                id: "battery", title: "Battery", value: Format.percent(b.percent), valueColor: Warnings.isLow(b) ? Theme.warning : .primary,
                sub: parts.isEmpty ? (b.isCharging ? "Charging" : nil) : parts.joined(separator: " · "), icon: .battery, fill: Theme.Palette.success,
                spark: .metric(.battery), fixedMax: 1, page: .section(.battery))
        case .sensors:
            guard let hottest = s.hottest else { return nil }
            let parts = [
                SensorSummary.value(.gpu, in: s).map { "GPU \(t($0))" }, SensorSummary.value(.ssd, in: s).map { "SSD \(t($0))" },
            ].compactMap { $0 }
            return Tile(
                id: "sensors", title: "Sensors", value: t(hottest.celsius), valueColor: Warnings.color(celsius: hottest.celsius),
                sub: parts.isEmpty ? hottest.name : parts.joined(separator: " · "), icon: .sensors, fill: Theme.Palette.fan.light,
                spark: .metric(.temperature), page: .section(.sensors))
        case .ai:
            return nil
        }
    }

    /// Fans: this page only, after the sections.
    static func fansTile(_ s: Snapshot) -> Tile? {
        FanSummary.state(s.fans).map { state in
            Tile(
                id: "fans", title: "Fans", value: state.rawValue, valueColor: state == .nearMax ? Theme.warning : .primary,
                sub: FanSummary.rpm(s.fans).map(Format.rpm), icon: .fan, fill: Theme.Palette.fan.light, spark: nil, page: .section(.sensors))
        }
    }

    var body: some View {
        @Bindable var settings = settings
        VStack(alignment: .leading, spacing: 12) {
            let interval = VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Text("Update every").font(.system(size: 13)).foregroundStyle(Theme.muted)
                    CompactSegments(
                        title: "Update every", selection: $settings.interval, options: AppSettings.intervals.map { ($0, AppSettings.intervalLabel($0)) }, size: 12)
                }
                Text("Updates pause while Heron's window is not active.").font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
            .fixedSize()
            // Beside the heading when both fit, else under it.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .bottom) {
                    Text("At a glance").font(Theme.display(22)).fixedSize()
                    Spacer(minLength: 16)
                    interval
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("At a glance").font(Theme.display(22))
                    interval
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: Self.columns(width)), spacing: 14) {
                ForEach(Self.tiles(snapshot, settings)) { tile in
                    GlanceTile(tile: tile, hovered: tile.id == hovered) { open(tile.page) }
                }
            }
            .opacity(snapshot.awaitingReadings ? 0 : 1)
        }
    }
}

/// One tile: its name, the number, the coloured icon tile at the top right; hovered, a line of
/// detail; its last ten minutes along the foot, edge to edge.
struct GlanceTile: View {
    var tile: AtAGlance.Tile
    var action: () -> Void
    @State private var hovered: Bool
    @Environment(Monitor.self) private var monitor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(tile: AtAGlance.Tile, hovered: Bool = false, action: @escaping () -> Void) {
        self.tile = tile; self.action = action; _hovered = State(initialValue: hovered)
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center, spacing: 6) {
                    Text(tile.title).font(.system(size: 13)).foregroundStyle(Theme.muted).lineLimit(1)
                    Spacer(minLength: 0)
                    HeronIconView(tile.icon, size: 16).foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(Color(nsColor: NSColor(hex: tile.fill)), in: RoundedRectangle(cornerRadius: 6))
                        .scaleEffect(hovered ? Motion.glanceRest : 1, anchor: .bottom)
                        .animation(Motion.on(Motion.glance, reduce: reduceMotion), value: hovered)
                }
                // Hovered, the number settles smaller from its foot to make room for the line (.gz).
                Text(tile.value).font(Theme.display(26)).foregroundStyle(tile.valueColor).lineLimit(1).minimumScaleFactor(0.5)
                    .scaleEffect(hovered ? Motion.glanceRest : 1, anchor: .bottomLeading)
                    .animation(Motion.on(Motion.glance, reduce: reduceMotion), value: hovered)
                Text(tile.sub ?? "").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.tail)
                    .offset(y: hovered ? 0 : 5)
                    .animation(Motion.on(Motion.quick, reduce: reduceMotion), value: hovered)
                    .opacity(hovered ? 1 : 0)
                    .animation(Motion.on(Motion.fade, reduce: reduceMotion), value: hovered)
                Spacer(minLength: 0)
            }
            // The words stop above the spark (64 pt and the 100% line's label): the hovered line
            // under the number was struck through by the scale's dashed line.
            .padding(.leading, 16).padding(.trailing, 12).padding(.top, 12).padding(.bottom, tile.spark == nil ? 0 : GlanceTile.sparkRoom)
            .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
            .overlay(alignment: .bottom) {
                if let source = tile.spark {
                    let values = monitor.history.series(source, seconds: 600, points: 30)
                    if values.count > 1 {
                        GlanceSpark(values: values, color: Color(nsColor: NSColor(hex: tile.fill)), fixedMax: tile.fixedMax).frame(height: 64)
                            .overlay { detail }
                    }
                }
            }
            .background(Theme.sheet)
            .clipShape(RoundedRectangle(cornerRadius: Paper.radius))
            .background(RoundedRectangle(cornerRadius: Paper.radius).fill(Theme.sheet).paperShadow())
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in hovered = inside }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(tile.title): \(tile.value)" + (tile.sub.map { ", \($0)" } ?? ""))
        .accessibilityHint("Opens its page")
    }
}

extension GlanceTile {
    /// The room the spark takes at the tile's foot: its 64 pt and the 100% label over its top.
    static let sparkRoom: CGFloat = 74

    /// Hovered, the spark's scale (.gzd): the 100% line on a share, and how far back it reaches.
    fileprivate var detail: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                if tile.fixedMax != nil {
                    Path { p in
                        p.move(to: CGPoint(x: 0, y: 1)); p.addLine(to: CGPoint(x: geo.size.width, y: 1))
                    }
                    .stroke(Theme.muted.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    // On its line at the right end, the line running into it: under the line, it read
                    // as the level of the curve beneath.
                    Self.scaleLabel("100%").fixedSize().position(x: geo.size.width - 26, y: 1)
                }
                HStack {
                    Self.scaleLabel("10 min ago")
                    Spacer(minLength: 4)
                    Self.scaleLabel("now")
                }
                .padding(.horizontal, 10).padding(.bottom, 8)
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .opacity(hovered ? 1 : 0)
        .animation(Motion.on(Motion.detail, reduce: reduceMotion), value: hovered)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    fileprivate static func scaleLabel(_ text: String) -> some View {
        Text(text).font(.system(size: 11, weight: .semibold)).lineLimit(1)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(Theme.sheet.opacity(0.85), in: RoundedRectangle(cornerRadius: 3))
    }
}

/// A tile's sparkline: the line over a fill fading to nothing, from edge to edge.
struct GlanceSpark: View {
    var values: [Double]
    var color: Color
    var fixedMax: Double?

    var body: some View {
        Canvas { ctx, size in
            let top = fixedMax ?? max(values.max() ?? 0, 0.0001) * 1.1
            let n = values.count
            guard n > 1 else { return }
            var line = Path()
            for (i, v) in values.enumerated() {
                let p = CGPoint(x: size.width * CGFloat(i) / CGFloat(n - 1), y: size.height - 2 - (size.height - 6) * CGFloat(min(1, max(0, v / top))))
                if i == 0 { line.move(to: p) } else { line.addLine(to: p) }
            }
            var area = line
            area.addLine(to: CGPoint(x: size.width, y: size.height)); area.addLine(to: CGPoint(x: 0, y: size.height)); area.closeSubpath()
            ctx.fill(
                area,
                with: .linearGradient(
                    Gradient(colors: [color.opacity(0.28), color.opacity(0)]), startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: size.height)))
            ctx.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Motion

/// Every curve and delay the Heron window moves with, from the mockup, in one place. `on` gives
/// nil under Reduce Motion, so nothing moves (the mockup's `* { transition: none }`).
enum Motion {
    /// The mockup's cubic-bezier(.2, .8, .2, 1): quick out, soft landing.
    static func settle(_ seconds: Double) -> Animation { .timingCurve(0.2, 0.8, 0.2, 1, duration: seconds) }
    /// CSS `ease`.
    static func ease(_ seconds: Double) -> Animation { .timingCurve(0.25, 0.1, 0.25, 1, duration: seconds) }

    /// A tile's number and icon settling (.gz).
    static let glance = settle(0.5)
    /// Hovered scale of a tile's number and icon: the mockup's 1 against its resting 1.14.
    static let glanceRest: CGFloat = 1 / 1.14
    /// The quick column's text, bar and parts sliding; a tile's line sliding up (.cz, .cb, .cq, .gq).
    static let quick = settle(0.35)
    /// A line or the parts fading in, just after the slide starts (.gq, .cq).
    static let fade = ease(0.3).delay(0.08)
    /// A tile's scale over its spark (.gzd).
    static let detail = ease(0.3).delay(0.12)
    /// The hero's strip growing to its margins (.hm).
    static let morph = Animation.timingCurve(0.65, 0, 0.25, 1, duration: 0.55)
    /// The hero's wave fading out (.hma).
    static let heroFill = ease(0.5)
    /// The hero moving to another state: the card slides a little and fades (the pager).
    static let heroPage = settle(0.45)
    /// The way a hero card leaves and the next arrives: forward slides left, back slides right;
    /// under Reduce Motion it only fades.
    static func heroPageTransition(forward: Bool, reduce: Bool) -> AnyTransition {
        guard !reduce else { return .opacity }
        // A shuffle: the front card is flicked aside, tilting as it goes, while the next rises
        // from its place in the deck (a little smaller, tilted, lower) to the front.
        let side: CGFloat = forward ? -1 : 1
        return .asymmetric(
            insertion: .modifier(active: DeckCard(x: -7, y: 9, angle: 1.6, scale: 0.96, opacity: 0.6), identity: DeckCard()),
            removal: .modifier(active: DeckCard(x: side * 180, y: 14, angle: Double(side) * 7, scale: 0.94, opacity: 0), identity: DeckCard()))
    }
    /// The hero's chart fading in (.hmg).
    static let heroGraph = ease(0.5)
    /// The chart's labels, once the strip has grown (.hml).
    static let heroLabels = ease(0.35).delay(0.25)
    /// The now and span over the strip: in once the morph settles, out at once (.hf).
    static let footIn = ease(0.35).delay(0.35)
    static let footOut = ease(0.25)
    /// The pills on the wave leaving (.hr).
    static let restOut = ease(0.2)
    /// A chart's hover readout appearing (tipIn).
    static let tip = settle(0.18)
    static var tipIn: AnyTransition {
        .asymmetric(
            insertion: .opacity.combined(with: .offset(y: 4)).combined(with: .scale(scale: 0.96)), removal: .identity)
    }
    /// Seconds a fan glyph takes to reach a new speed.
    static let fanRamp = 0.6

    static func on(_ animation: Animation, reduce: Bool) -> Animation? { reduce ? nil : animation }
    /// A change made with `animation`, or at once under Reduce Motion.
    static func perform(_ animation: Animation, reduce: Bool, _ change: () -> Void) { withAnimation(on(animation, reduce: reduce), change) }

    /// Seconds per turn of a fan glyph, following its speed: one turn in 0.16 s at its maximum,
    /// slower below, at most 2.4 s; nil when the fan is off, so the glyph stands still.
    static func fanTurn(rpm: Double, maxRPM: Double) -> Double? {
        guard rpm > 0 else { return nil }
        let share = maxRPM > 0 ? min(1, rpm / maxRPM) : 0.5
        return min(2.4, max(0.16, 0.16 / max(share, 0.001)))
    }
}

/// A fan glyph's angle as its speed eases to a new one over `Motion.fanRamp`, with no jump.
struct FanRamp: Equatable {
    var start = Date.distantPast
    var base = 0.0
    var from = 0.0
    var to = 0.0

    /// Degrees per second for a turn time; 0 when still.
    static func rate(turn: Double?) -> Double { turn.map { 360 / $0 } ?? 0 }

    func rate(at t: Date) -> Double {
        let dt = max(0, t.timeIntervalSince(start)), r = Motion.fanRamp
        return dt < r ? from + (to - from) * dt / r : to
    }

    func angle(at t: Date) -> Double {
        let dt = max(0, t.timeIntervalSince(start)), r = Motion.fanRamp
        if dt < r { return base + from * dt + (to - from) * dt * dt / (2 * r) }
        return base + (from + to) * r / 2 + to * (dt - r)
    }

    mutating func set(rate newRate: Double, at t: Date) {
        let now = rate(at: t)
        base = angle(at: t).truncatingRemainder(dividingBy: 360)
        from = now; to = newRate; start = t
    }
}

/// A sideways swipe on the trackpad or Magic Mouse, while the pointer is over the hero: one step
/// per gesture, once it has gone `distance` points sideways more than up or down. Momentum after
/// the fingers lift never steps again.
@MainActor final class SwipeTracker {
    nonisolated static let distance: CGFloat = 50
    private var monitor: Any?
    private var travel: CGFloat = 0
    private var fired = false

    /// The step a gesture's sideways travel asks for: fingers to the left (content moving left)
    /// is the next card, to the right the previous one; nil until it is far enough.
    nonisolated static func step(travel: CGFloat) -> Int? {
        abs(travel) < distance ? nil : travel < 0 ? 1 : -1
    }

    func start(_ go: @escaping (Int) -> Void) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .swipe]) { [weak self] event in
            guard let self else { return event }
            if event.type == .swipe {
                // A three-finger swipe (when the system hands it to apps): deltaX is +1 or -1.
                if event.deltaX != 0 { go(event.deltaX > 0 ? -1 : 1) }
                return nil
            }
            guard event.momentumPhase.isEmpty else { return abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? nil : event }
            if event.phase.contains(.began) { travel = 0; fired = false }
            let sideways = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
            guard sideways else { return event }
            travel += event.scrollingDeltaX
            if !fired, let step = Self.step(travel: travel) {
                fired = true
                go(step)
            }
            if event.phase.contains(.ended) || event.phase.contains(.cancelled) { travel = 0; fired = false }
            // A sideways swipe is the hero's: the page under it does not scroll.
            return nil
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        travel = 0
        fired = false
    }
}
