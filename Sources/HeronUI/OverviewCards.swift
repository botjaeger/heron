import HeronCore
import SwiftUI

// MARK: - Sections

/// The overview: one full-width card per section, each with its icon tile, title, value and a ›
/// that opens its panel. Each card has one look.
struct OverviewSection: View {
    var snapshot: Snapshot
    /// One card alone, as Settings previews it: no frame reporting, no hover, nothing opens.
    var only: OverviewPart?
    /// heron-snap: the card drawn hovered with its "…" menu open.
    var debugMenu: OverviewPart?
    @Environment(Monitor.self) private var monitor
    @Environment(AppSettings.self) private var settings
    @Environment(DetailPanels.self) private var panels: DetailPanels?
    @Environment(AIUsageService.self) private var ai: AIUsageService?

    /// The sections drawn, top to bottom: the order Edit overview gives, without the hidden ones,
    /// Battery only on a Mac that has one, AI usage only once an AI account exists (`ai`).
    static func parts(order: [OverviewPart], hidden: Set<OverviewPart>, snapshot: Snapshot, ai: Bool = false) -> [OverviewPart] {
        order.filter { !hidden.contains($0) && ($0 != .battery || snapshot.battery?.present == true) && ($0 != .ai || ai) }
    }

    private var hasAI: Bool { !(ai?.accounts.isEmpty ?? true) }

    /// A card that needs attention (red border and ›): a hot CPU, GPU or sensor, a CPU or GPU busy
    /// for a whole minute, fans near full speed (Sensors card, where they show), critical memory
    /// pressure, a nearly full drive, a low battery. Thresholds from `Warnings` only.
    static func isHot(_ part: OverviewPart, in s: Snapshot) -> Bool {
        guard !s.awaitingReadings else { return false }  // no warning before the numbers it is about
        switch part {
        case .cpu: return SensorSummary.value(.cpu, in: s).map(Warnings.isHot) ?? false || Warnings.isBusy(lowestLastMinute: s.cpuLowestLastMinute)
        case .gpu: return SensorSummary.value(.gpu, in: s).map(Warnings.isHot) ?? false || Warnings.isBusy(lowestLastMinute: s.gpuLowestLastMinute)
        case .memory: return s.memory?.pressure == .critical
        case .disk: return !DriveSummary.nearlyFull(s).isEmpty
        case .sensors: return SensorSummary.value(.hottest, in: s).map(Warnings.isHot) ?? false || Warnings.fansAtMax(s.fans)
        case .battery: return s.battery.map(Warnings.isLow) ?? false
        case .network, .ai: return false
        }
    }

    /// The line a hot card adds, the user's next question: what is causing it. CPU: the app using
    /// the most CPU while the CPU is hot, as its share of the whole Mac ("74% of CPU": the card has
    /// no "100% = one core" caption, so "1038%" would read as nonsense); Memory: the app using the
    /// most memory at critical pressure.
    static func cause(_ part: OverviewPart, in s: Snapshot) -> (name: String, value: String)? {
        guard isHot(part, in: s) else { return nil }
        switch part {
        case .cpu:
            let cores = s.cpu?.cores.count ?? 0
            guard cores > 0 else { return nil }
            return s.topCPU.first.map { ($0.title, "\(Format.percent(ProcessUsage.cpuShare($0.cpu, cores: cores))) of CPU") }
        case .memory: return s.topMemory.first.map { ($0.title, Format.bytes($0.memory)) }
        default: return nil
        }
    }

    private var s: Snapshot { snapshot }

    var body: some View {
        let shown = only.map { [$0] } ?? Self.parts(order: settings.overviewOrder, hidden: settings.hiddenSections, snapshot: s, ai: hasAI)
        // Built once: the AI card and what VoiceOver reads for it share the model.
        let aiModel = shown.contains(.ai) ? ai.map { AICardModel(ai: $0, settings: settings.aiUsage) } : nil
        VStack(spacing: 8) {
            if let only {
                Card(trailingInset: 12, spacing: 8) { card(only, ai: aiModel) }
                    .overlay(alignment: .trailing) { Chevron(color: only.color, hot: Self.isHot(only, in: s)).padding(.trailing, 7) }
                    .overlay { if Self.isHot(only, in: s) { RoundedRectangle(cornerRadius: Paper.radius).strokeBorder(Theme.warning.opacity(0.45), lineWidth: 1) } }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(only.title), \(spokenValue(only, ai: aiModel))")
            } else {
                ForEach(shown) { part in
                    OverviewCardFrame(
                        part: part, open: panels?.open == part, focused: panels?.focused == part,
                        hot: Self.isHot(part, in: s), canHide: CardMenu.canHide(part, shown: shown),
                        spokenValue: spokenValue(part, ai: aiModel), panels: panels, debugMenu: debugMenu == part
                    ) {
                        card(part, ai: aiModel)
                    }
                    .zIndex(debugMenu == part ? 1 : 0)
                }
            }
        }
    }

    /// A card with no readings yet (`Snapshot.awaitingReadings`, the first half second) keeps its
    /// size and draws its title alone, where its title sits: no "0%", no "–", and no jump when
    /// the numbers arrive. AI usage has readings of its own.
    private func card(_ part: OverviewPart, ai model: AICardModel?) -> some View {
        let waiting = s.awaitingReadings && part != .ai
        return VStack(alignment: .leading, spacing: 8) { cardContent(part, ai: model) }
            .opacity(waiting ? 0 : 1)
            .overlayPreferenceValue(CardTitleAnchor.self) { anchor in
                if waiting, let anchor {
                    GeometryReader { geo in
                        let frame = geo[anchor]
                        // Leading: the anchor also spans a chip (memory pressure) the title alone leaves out.
                        title(part).frame(width: frame.width, height: frame.height, alignment: .leading).position(x: frame.midX, y: frame.midY)
                    }
                }
            }
    }

    @ViewBuilder private func cardContent(_ part: OverviewPart, ai model: AICardModel?) -> some View {
        switch part {
        case .cpu: cpuCard
        case .gpu: gpuCard
        case .memory: memoryCard
        case .network: networkCard
        case .disk: diskCard
        case .sensors: sensorsCard
        case .battery: batteryCard
        case .ai: aiCard(model)
        }
        if let cause = Self.cause(part, in: s) { causeLine(cause) }
    }

    private var range: Int { settings.graphRange.rawValue }

    /// What VoiceOver reads for a card: "CPU, 34%, shows details".
    private func spokenValue(_ part: OverviewPart, ai model: AICardModel?) -> String {
        if s.awaitingReadings && part != .ai { return "no reading yet" }
        switch part {
        case .cpu: return Format.percent(s.cpu?.total ?? 0)
        case .gpu: return Format.percent(s.gpu?.device ?? 0)
        case .memory: return Format.percent(s.memory?.usedFraction ?? 0)
        case .network:
            return
                "down \(Format.rate(s.network?.downBytesPerSecond ?? 0, bits: settings.networkInBits)), up \(Format.rate(s.network?.upBytesPerSecond ?? 0, bits: settings.networkInBits))"
        case .disk:
            let shown = DriveSummary.onCard(s, settings.overviewDrives)
            guard let root = shown.first else { return "–" }
            if shown.count > 1 {
                return shown.map { "\($0.name) \(Format.diskBytes($0.available)) free\(Warnings.isNearlyFull($0) ? ", nearly full" : "")" }.joined(separator: ", ")
            }
            return "\(Format.diskBytes(root.available)) free of \(Format.diskBytes(root.total))"
        case .sensors:
            if let t = SensorSummary.cardTemperatures(settings.sensorCard, nameHottest: settings.nameHottest, in: s).first {
                return "\(t.label) \(Format.temperature(t.celsius, unit: settings.temperatureUnit))"
            }
            return FanSummary.rpm(s.fans).map { "fans \(Format.rpm($0))" } ?? "no readings"
        case .battery: return s.battery.map { "\(Format.percent($0.percent)), \(BatteryStatus.text($0))" } ?? "–"
        case .ai: return model?.spoken ?? "no accounts"
        }
    }

    // MARK: Pieces

    /// The tile, the title with an optional line under it, an optional chip, and the "…" menu while
    /// the pointer is on the card.
    private func title(_ part: OverviewPart, note: Text? = nil, chip: (text: String, tint: Theme.Tint)? = nil) -> some View {
        HStack(spacing: 8) {
            IconTile(part: part, battery: s.awaitingReadings ? nil : s.battery)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Text(part.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(part.titleColor).lineLimit(1).fixedSize()
                    if let chip {
                        Text(chip.text).font(.system(size: 11, weight: .semibold)).foregroundStyle(chip.tint.text)
                            .padding(.horizontal, 7).padding(.vertical, 1)
                            .background(chip.tint.fill, in: Capsule())
                            .fixedSize()
                    }
                    CardMenuButton(part: part)
                }
                .frame(height: 17)
                if let note { note.font(.system(size: 11)).foregroundStyle(Theme.muted).monospacedDigit().lineLimit(1) }
            }
        }
        .frame(minHeight: 26)
        // A minimum alone lets a stack of cards squeeze a title with a note: the page then drew less than it asked for.
        .fixedSize(horizontal: false, vertical: true)
        .anchorPreference(key: CardTitleAnchor.self, value: .bounds) { $0 }
    }

    private func percent(_ fraction: Double) -> some View { BigNumber(number: wholePercent(fraction), unit: "%", unitColor: Theme.muted) }

    /// A temperature as every card writes it (`temperatureText`), nil without a reading.
    private func temperature(_ celsius: Double?) -> Text? { celsius.map { temperatureText($0, settings) } }

    /// "79° · 14 W": the parts that have a value, joined by a dot.
    private func joined(_ parts: [Text?]) -> Text? {
        let present = parts.compactMap { $0 }
        guard var result = present.first else { return nil }
        for part in present.dropFirst() { result = result + Text(" · ") + part }
        return result
    }

    /// "Top: Xcode · 74% of CPU" under a hot card, over a dashed rule.
    private func causeLine(_ cause: (name: String, value: String)) -> some View {
        HStack(spacing: 4) {  // a word space, so "Top: node · 16% of CPU" reads as one line
            Text("Top:")
            Text(cause.name).fontWeight(.semibold).foregroundStyle(Color.primary).lineLimit(1).truncationMode(.middle)
            Text("· \(cause.value)").monospacedDigit().fixedSize()
            Spacer(minLength: 0)
        }
        .font(.system(size: 12)).foregroundStyle(Theme.muted)
        .padding(.top, 8)
        .overlay(alignment: .top) { DashedRule() }
    }

    // MARK: Cards

    /// The last minutes of a history as a small line in a card's title row.
    private func spark(_ metrics: [(Metric, Color)], width: CGFloat) -> some View {
        let series = metrics.map { (monitor.history.series(.metric($0.0), seconds: range, points: 60), $0.1) }
        let share = metrics.first?.0 == .gpu
        let top = share ? 1 : max(series.flatMap(\.0).max() ?? 0, 0.0001) * 1.1
        let covered = metrics.first.map { TimeAxis.coverage(recorded: monitor.history.seconds(.metric($0.0)), range: range) } ?? 0
        return TimeCovered(fraction: covered) {
            ZStack {
                ForEach(series.indices.reversed(), id: \.self) { i in
                    if series[i].0.count > 1 { Sparkline(values: series[i].0, color: series[i].1, fixedMax: top, lineWidth: 1.4, fill: i == 0) }
                }
            }
        }
        .frame(height: 24)
        .frame(minWidth: 40, maxWidth: width)
    }

    @ViewBuilder private var cpuCard: some View {
        let user = s.cpu?.user ?? 0, system = s.cpu?.system ?? 0, total = s.cpu?.total ?? 0
        let trail = joined([temperature(SensorSummary.value(.cpu, in: s)), s.power?.cpu.map { Text(Format.watts($0)) }])
        HStack {
            title(.cpu, note: Text(PartNames.cpu))
            Spacer(minLength: 8)
            percent(total)
        }
        UserSystemBars(
            total: monitor.history.series(.cpu, seconds: range, points: 60),
            system: monitor.history.series(.cpuSystem, seconds: range, points: 60),
            user: user, systemNow: system, height: 36, trailing: trail, slots: 60)
    }

    @ViewBuilder private var gpuCard: some View {
        let hot = SensorSummary.value(.gpu, in: s)
        let foot = joined([
            hot.map { Text(Format.temperature($0, unit: settings.temperatureUnit)).foregroundStyle(Warnings.isHot($0) ? Theme.warning : Theme.muted) },
            s.power?.gpu.map { Text(Format.watts($0)) },
        ])
        HStack(spacing: 12) {
            // The name before the line: an even share of the row cut it to "M3 Max · 30…".
            title(.gpu, note: Text(PartNames.gpu(s))).layoutPriority(1)
            Spacer(minLength: 0)
            spark([(.gpu, Theme.gpu)], width: 90)
            percent(s.gpu?.device ?? 0)
        }
        if let foot { foot.font(.system(size: 12)).foregroundStyle(Theme.muted).monospacedDigit().lineLimit(1) }
    }

    /// Memory's chip after the title: the pressure level when it is not normal.
    private var pressureChip: (text: String, tint: Theme.Tint)? {
        switch s.memory?.pressure {
        case .warning: return ("Warning", .caution)
        case .critical: return ("Critical", .warning)
        default: return nil
        }
    }

    @ViewBuilder private var memoryCard: some View {
        let m = s.memory
        HStack {
            title(.memory, note: Text("Unified memory"), chip: pressureChip)
            Spacer(minLength: 8)
            BigNumber(number: String(format: "%.1f", Double(m?.used ?? 0) / 1_073_741_824), unit: "of \(MemorySummary.installed(m?.total ?? 0))")
        }
        MemorySummary(memory: m)
    }

    /// "↓ 31 KB/s" over "↑ 8 KB/s": download in the network colour, upload in the second rate colour.
    private func rate(_ arrow: String, _ bytes: Double, _ color: Color) -> some View {
        Text("\(arrow) \(Format.rate(bytes, bits: settings.networkInBits))").font(Theme.number(13, weight: .semibold)).foregroundStyle(color).lineLimit(1).fixedSize()
    }

    @ViewBuilder private var networkCard: some View {
        HStack(spacing: 12) {
            // Beside a long name the interface goes, whole: "Wi-Fi · e…" read as cut off.
            ViewThatFits(in: .horizontal) {
                title(.network, note: Text(PartNames.network(s)))
                title(.network, note: s.network.map { Text($0.interfaceKind) })
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            spark([(.networkDown, Theme.network), (.networkUp, Theme.upload)], width: 70)
            VStack(alignment: .trailing, spacing: 1) {
                rate("↓", s.network?.downBytesPerSecond ?? 0, Theme.network)
                rate("↑", s.network?.upBytesPerSecond ?? 0, Theme.upload)
            }
            // The rates change width each second: the line beside them keeps its place.
            .frame(minWidth: 82, alignment: .trailing)
        }
    }

    /// "644 of 995 GB": the used number alone when both share a unit, else both in full.
    static func usedOf(_ used: UInt64, _ total: UInt64) -> (number: String, unit: String) {
        let u = NumberParts.split(Format.diskBytes(used)), t = NumberParts.split(Format.diskBytes(total))
        return u.unit == t.unit ? (u.number, "of \(Format.diskBytes(total))") : (Format.diskBytes(used), "of \(Format.diskBytes(total))")
    }

    @ViewBuilder private var diskCard: some View {
        let shown = DriveSummary.onCard(s, settings.overviewDrives)
        let root = shown.count == 1 ? shown.first : nil
        let full = root.map(Warnings.isNearlyFull) ?? false
        let note = shown.count > 1 ? DriveSummary.count(shown.count, of: s.disk?.volumes.count ?? 0) : root?.name
        HStack {
            title(.disk, note: note.map { Text($0) })
            Spacer(minLength: 8)
            if let root {
                BigNumber(number: Format.diskBytes(root.available), unit: "free of \(Format.diskBytes(root.total))", color: full ? Theme.warning : .primary)
            }
        }
        if let root { Meter(fraction: root.usedFraction, color: full ? Theme.warning : OverviewPart.disk.color) }
        if shown.count > 1 { ForEach(shown) { DriveLine(volume: $0) } }
        if let d = s.disk {
            Text("Read \(Format.rate(d.readBytesPerSecond)) · Write \(Format.rate(d.writeBytesPerSecond))").font(.system(size: 12)).foregroundStyle(Theme.muted)
                .monospacedDigit().lineLimit(1)
        }
    }

    private func fanSpeeds(_ number: String, unit: String) -> some View {
        (Text(number).font(Theme.number(13, weight: .semibold)).foregroundStyle(Color.primary)
            + Text(unit).font(.system(size: 11)).foregroundStyle(Theme.muted))
            .lineLimit(1).fixedSize()
    }

    @ViewBuilder private var sensorsCard: some View {
        let fans = s.fans
        HStack {
            title(.sensors, note: Text(PartNames.sensors(s, hideUnknown: settings.hideUnknownSensors)))
            Spacer(minLength: 8)
            // Settings › Menu Bar › Fans, Dropdown: each fan in the title row, or not at all.
            if settings.sensorCardFans, let rpm = FanSummary.rpm(fans) {
                HStack(spacing: 4) {
                    SpinningFan(rpm: rpm).foregroundStyle(Theme.fan)
                    // Each fan when they fit whole, else their average (`FanSummary.rpm`, as the
                    // menu bar shows it); never a speed cut short ("7,4…").
                    ViewThatFits(in: .horizontal) {
                        fanSpeeds(FanSummary.speeds(fans), unit: " rpm")
                        fanSpeeds(NumberParts.split(Format.rpm(rpm)).number, unit: " rpm average")
                    }
                }
            }
        }
        // Settings › Menu Bar › Dropdown: up to five, in the order picked.
        let temps = SensorSummary.cardTemperatures(settings.sensorCard, nameHottest: settings.nameHottest, in: s)
        if temps.isEmpty {
            Text("This Mac does not report any temperature sensors to Heron.").font(.system(size: 12)).foregroundStyle(Theme.muted)
        } else {
            HStack(alignment: .bottom, spacing: temps.count > 3 ? 14 : 26) {
                ForEach(temps, id: \.item) { t in
                    VStack(alignment: .leading, spacing: 1) {
                        // A named hottest sensor ("Hottest · CPU P-core 12") gives way first, and
                        // whole: "Hottest · CPU…" read as a cut-off reading, so it falls back to "Hottest".
                        ViewThatFits(in: .horizontal) {
                            Text(t.label).fixedSize()
                            Text(t.item == .hottest ? "Hottest" : t.label).lineLimit(1)
                        }
                        .font(.system(size: 11)).foregroundStyle(Theme.muted)
                        Text(Format.temperature(t.celsius, unit: settings.temperatureUnit)).font(Theme.number(19, weight: .semibold))
                            .foregroundStyle(Warnings.color(celsius: t.celsius)).fixedSize()
                    }
                    .layoutPriority(t.item == .hottest && settings.nameHottest ? 0 : 1)
                }
                Spacer(minLength: 0)
            }
        }
    }

    @ViewBuilder private var batteryCard: some View {
        if let b = s.battery, b.present {
            HStack {
                title(.battery, note: Text(BatteryStatus.text(b)))
                Spacer(minLength: 8)
                percent(b.percent)
            }
            ChargeMeter(battery: b)
        }
    }

    /// The tile, "AI Usage" over which limits these are, and the summary pill; the rows from `AICardBody`.
    @ViewBuilder private func aiCard(_ model: AICardModel?) -> some View {
        HStack {
            // Beside a long pill the count goes, whole: "Your chosen limits…" read as cut off.
            ViewThatFits(in: .horizontal) {
                title(.ai, note: model.map { Text($0.footer) })
                title(.ai, note: model.map { Text($0.lead) })
            }
            Spacer(minLength: 8)
            if settings.aiUsage.cardPill, let pill = model?.pill { AIPill(text: pill.text, tint: pill.tint) }
        }
        if let model { AICardBody(model: model) }
    }
}

/// What the overview card's "…" menu does, as pure rules.
enum CardMenu {
    /// "Customize Card…": the section's page in the Heron window, with its options.
    static func route(_ part: OverviewPart) -> SettingsRoute { .options(part) }
    /// "Hide from Dropdown": never the last card the popover shows.
    static func canHide(_ part: OverviewPart, shown: [OverviewPart]) -> Bool { shown.contains(part) && shown.count > 1 }
}

/// The card's state its "…" button reads: shown while the pointer (or keyboard) is on the card.
struct CardMenuState: Equatable {
    var shown = false
    var canHide = true
}

private struct CardMenuKey: EnvironmentKey { static let defaultValue: CardMenuState? = nil }
extension EnvironmentValues {
    var cardMenu: CardMenuState? {
        get { self[CardMenuKey.self] }
        set { self[CardMenuKey.self] = newValue }
    }
}

/// The "…" after a card's title: "Customize Card…" and "Hide from Dropdown".
struct CardMenuButton: View {
    var part: OverviewPart
    @Environment(\.cardMenu) private var state
    @Environment(AppSettings.self) private var settings
    @Environment(AppServices.self) private var services

    var body: some View {
        if let state, state.shown {
            // The label is an image: AppKit draws a menu's label from its text and images only,
            // so a SwiftUI-drawn glyph there never showed. The square behind it is SwiftUI's.
            Menu {
                CardMenuItems(part: part, canHide: state.canHide)
            } label: {
                Image(nsImage: HeronIcon.more.templateImage(size: 14, weight: 2.8))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .frame(width: 24, height: 17)
            .background(Color.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
            .foregroundStyle(Color.primary)
            .accessibilityLabel("\(part.title) card options")
        }
    }
}

/// The card menu's items drawn as an open macOS menu, for heron-snap's render of it.
struct DrawnCardMenu: View {
    var part: OverviewPart
    var canHide: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            CardMenuItems(part: part, canHide: canHide)
        }
        .buttonStyle(DrawnMenuItemStyle())
        .font(.system(size: 13))
        .padding(5)
        .frame(width: 200, alignment: .leading)
        .background(Theme.settingsCard, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
        .fixedSize()
    }
}

/// A drawn menu item: its title, greyed when it is disabled.
private struct DrawnMenuItemStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(enabled ? Color.primary : Theme.muted)
            .padding(.horizontal, 9).frame(height: 22)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The card menu's items (the "…" menu and the card's right-click menu).
struct CardMenuItems: View {
    var part: OverviewPart
    var canHide: Bool
    @Environment(AppSettings.self) private var settings
    @Environment(AppServices.self) private var services

    var body: some View {
        Button("Customize Card…") { services.openSettings(CardMenu.route(part)) }
        Divider()
        Button("Hide from Dropdown") { settings.setHidden(part, true) }.disabled(!canHide)
    }
}

/// An overview card: full width, with room on the right for the › that opens the section's panel.
/// Under the pointer, under the keyboard or with its panel open it has a 2 pt navy ring (and the
/// pointer's card its "…" menu); a hot card has a red border and ›.
/// It reports its frame so the pointer can be matched to it and its panel lined up with it; a
/// click opens its panel at once. VoiceOver: a button, "CPU, 34%, shows details".
struct OverviewCardFrame<Content: View>: View {
    var part: OverviewPart
    var open = false
    var focused = false
    var hot = false
    var canHide = true
    var spokenValue = ""
    var panels: DetailPanels?
    /// heron-snap: drawn as under the pointer, with its "…" menu open.
    var debugMenu = false
    @ViewBuilder var content: Content
    @State private var pointerOn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var hovered: Bool { pointerOn || debugMenu }

    /// The navy ring: on the card under the pointer, the keyboard's, or the one whose panel is open.
    static func ringed(hovered: Bool, open: Bool, focused: Bool) -> Bool { hovered || open || focused }

    var body: some View {
        Card(trailingInset: 12, spacing: 8) { content }
            .overlay(alignment: .trailing) { Chevron(hovered: hovered, open: open, color: part.color, hot: hot).padding(.trailing, 7) }
            .overlay {
                // The card under the pointer, the keyboard's or the one whose panel is open: a 2 pt
                // navy ring (Panels mockup). A hot card keeps its red border under it.
                if hot { RoundedRectangle(cornerRadius: Paper.radius).strokeBorder(Theme.warning.opacity(0.45), lineWidth: 1) }
                if Self.ringed(hovered: hovered, open: open, focused: focused) {
                    // Inside the card's edge: drawn outside, the scroll view clipped its sides. The text
                    // navy, which keeps 3:1 on the dark stock; the fill navy barely showed there.
                    RoundedRectangle(cornerRadius: Paper.radius).strokeBorder(Theme.navyText, lineWidth: 2)
                }
            }
            // The ring comes and goes in 0.15 s (Panels mockup `.pc`), at once under Reduce Motion.
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: Self.ringed(hovered: hovered, open: open, focused: focused))
            // heron-snap's open menu (a real menu cannot be rendered off screen) is drawn over the
            // whole card: drawn inside the title row, the card's later rows painted over it.
            .overlay(alignment: .topLeading) {
                if debugMenu { DrawnCardMenu(part: part, canHide: canHide).padding(.leading, 60).padding(.top, 46) }
            }
            .environment(\.cardMenu, CardMenuState(shown: hovered || focused, canHide: canHide))
            .contentShape(Rectangle())
            .onHover { pointerOn = $0 }
            .onTapGesture { act() }
            .contextMenu { CardMenuItems(part: part, canHide: canHide) }
            .background {
                GeometryReader { geo in
                    // In the popover root's space, not `.global`: global is the popover WINDOW's
                    // space, which starts 13 pt outside the hosting view the pointer is read in.
                    let frame = geo.frame(in: .named(PopoverRoot.space))
                    Color.clear
                        .onAppear { panels?.reportFrame(part, frame) }
                        .onChange(of: frame) { _, new in panels?.reportFrame(part, new) }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(part.title), \(spokenValue), shows details")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { act() }
    }

    private func act() { panels?.openNow(part) }
}

/// Where a card's title row sits, so a card still waiting for its readings draws the title alone
/// in the same place (`OverviewSection.card`).
struct CardTitleAnchor: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}
