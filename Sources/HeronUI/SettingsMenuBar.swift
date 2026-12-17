import HeronCore
import SwiftUI

// MARK: - Menu Bar

/// The real menu bar item, live, before the clock, on a light or dark strip of menu bar: Settings ›
/// Menu Bar's preview and the first run's. A wider item than the strip shrinks to fit it.
/// `hot`: drawn from `MenuBarPane.hot` readings (the page's Normal | Hot preview). `showsClock`:
/// off in narrow places (Settings › General's Menu bar card), where the item alone fills the strip:
/// with the clock beside it, the clock took the whole strip and the item was drawn at no width.
struct MenuBarStrip: View {
    var dark: Bool
    var height: CGFloat = 32
    var hot = false
    var showsClock = true
    @Environment(AppSettings.self) private var settings
    @Environment(Monitor.self) private var monitor
    /// Optional: the first run shows this strip before the app has any AI accounts.
    @Environment(AIUsageService.self) private var ai: AIUsageService?

    var body: some View {
        let ink = MenuBarPane.ink(dark)
        let snapshot = hot ? MenuBarPane.hot(monitor.snapshot) : monitor.snapshot
        // Coloured items are drawn in this strip's ink; plain ones as the template macOS tints.
        // The image is drawn outside this view's observation: `observe` reads the settings here so
        // a change redraws the strip at once, not at the next reading.
        let label = MenuBarLabel(
            snapshot: snapshot, history: monitor.history, settings: MenuBarLabel.observe(settings), ink: dark ? .white : .black, dark: dark, ai: ai)
        let preview = MenuBarRenderer.image(for: label)
        HStack(spacing: 18) {
            Spacer(minLength: 0)
            Image(nsImage: preview)
                .renderingMode(preview.isTemplate ? .template : .original)
                .resizable().interpolation(.high).scaledToFit()
                .frame(maxWidth: preview.size.width, maxHeight: preview.size.height)
                .foregroundStyle(ink)
                .accessibilityLabel("Menu bar preview: \(label.spokenValue)")
            if showsClock {
                HStack(spacing: 8) {
                    Text(Date(), format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                    Text(Date(), format: .dateTime.hour().minute())
                }
                .font(.system(size: 13, weight: .medium)).monospacedDigit().fixedSize()
            }
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 14)
        .frame(height: height)
        .background(MenuBarPane.barColor(dark), in: RoundedRectangle(cornerRadius: 5))
    }
}

/// Settings › Menu Bar (the Heron window's Menu bar page): the whole item live on a strip of menu
/// bar, light or dark, normal or hot (a preview only); the look every item shares, greyed with
/// its reason where the selected item can't use it; the selected item's "Shows as" and own
/// options; and the items in menu bar order (drag a row to reorder, switch to show).
public struct MenuBarPane: View {
    @Environment(AppSettings.self) private var settings
    @Environment(Monitor.self) private var monitor
    @Environment(\.colorScheme) private var colorScheme
    /// The preview's menu bar; nil follows this window's appearance.
    @State private var darkStrip: Bool?
    /// The preview as on a hot, busy Mac: how red warnings look. Never a setting.
    @State private var hotPreview: Bool
    @State private var selected: MenuItemKind
    @State private var dragging: MenuItemKind?
    /// The row the dragged one would land on: the insert line is drawn over it.
    @State private var over: MenuItemKind?

    /// `dragging`, `over` and `hot`: a drag under way and the hot preview, for heron-snap.
    public init(selected: MenuItemKind = .cpu, dragging: MenuItemKind? = nil, over: MenuItemKind? = nil, hot: Bool = false) {
        _selected = State(initialValue: selected)
        _dragging = State(initialValue: dragging)
        _over = State(initialValue: over)
        _hotPreview = State(initialValue: hot)
    }

    public var body: some View {
        let dark = darkStrip ?? (colorScheme == .dark)
        VStack(alignment: .leading, spacing: 18) {
            PageHeading(label: "Customize", title: "Menu bar") { EmptyView() }
            stripCard(dark: dark)
            HStack(alignment: .top, spacing: 18) {
                VStack(spacing: 18) {
                    appearance
                    detail(dark: dark)
                }
                .frame(maxWidth: .infinity, alignment: .top)
                itemList.frame(maxWidth: .infinity, alignment: .top)
            }
        }
        .background { reorderShortcuts }
    }

    /// The menu bar behind the preview, light or dark.
    static func barColor(_ dark: Bool) -> Color {
        Color(nsColor: NSColor(hex: dark ? Theme.Palette.menuBarBackgrounds.dark[0] : Theme.Palette.menuBarBackgrounds.light[0]))
    }

    static func ink(_ dark: Bool) -> Color {
        Theme.resolved(Theme.Palette.menuBarInk, dark: dark)
    }

    /// The preview's Hot: this Mac's readings with every sensor past `Warnings.hotCelsius`, the
    /// CPU busy for a minute and the fans near their top speed, so the red warnings show.
    static func hot(_ s: Snapshot) -> Snapshot {
        var hot = s
        for i in hot.sensors.indices { hot.sensors[i].celsius = max(hot.sensors[i].celsius, Warnings.hotCelsius + 6) }
        if let cpu = hot.cpu {
            let load = max(cpu.total, min(1, Warnings.busyLoad + 0.06))
            hot.cpu = CPUReading(user: load, system: 0, idle: 1 - load, cores: cpu.cores, loadAverage: cpu.loadAverage)
            hot.cpuLowestLastMinute = load
        }
        for i in hot.fans.indices where hot.fans[i].maxRPM > 0 {
            hot.fans[i].rpm = hot.fans[i].maxRPM * min(1, Warnings.fansNearMax + 0.05)
        }
        return hot
    }

    // MARK: The whole item

    private func stripCard(dark: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                SettingsCaption("In your menu bar")
                Spacer()
                CompactSegments(title: "Preview a normal or a hot Mac", selection: $hotPreview, options: [(false, "Normal"), (true, "Hot")], size: 12)
                CompactSegments(
                    title: "Preview on a light or dark menu bar", selection: Binding(get: { dark }, set: { darkStrip = $0 }),
                    options: [(false, "Light"), (true, "Dark")], size: 12)
            }
            MenuBarStrip(dark: dark, height: 44, hot: hotPreview)
        }
        .padding(.horizontal, 22).padding(.vertical, 18)
        .paperSheet(Theme.sheet)
    }

    /// Why a whole-item option does nothing for the selected item, or nil when it applies.
    enum Greyed {
        /// Colour: metric colours, or the menu bar's ink. AI usage colours its limits by provider.
        static func colour(_ kind: MenuItemKind) -> String? {
            kind == .ai || Theme.Palette.pair(for: kind.color) != nil ? nil : "No metric colour for \(kind.title): it uses the menu bar’s ink"
        }

        /// Red warnings: never for the network.
        static func warnings(_ kind: MenuItemKind) -> String? {
            kind == .network ? "A fast transfer is never a problem: Network never turns red" : nil
        }

        /// Labels: only a look with a tag before its value (and AI usage's limit names).
        static func labels(_ kind: MenuItemKind, _ style: MenuItemStyle) -> String? {
            if kind == .ai || kind.label(of: style) == .tag { return nil }
            if kind == .battery { return "Battery shows its icon, not a label" }
            if kind.label(of: style) == .bar { return "\(kind.title) as \(kind.title(of: style)) keeps its label over the bar" }
            return "\(kind.title) as \(kind.title(of: style)) has no label"
        }
    }

    /// What applies to the whole item: a row each, between dashed rules.
    private var appearance: some View {
        @Bindable var settings = settings
        let alone = settings.shownItems.isEmpty
        let style = settings.style(of: selected)
        // Every case `MenuBarSegment.isWarning` turns red for, the temperature in the user's unit.
        let hot = Format.temperature(Warnings.hotCelsius, unit: settings.temperatureUnit)
        return VStack(spacing: 0) {
            // With nothing shown the icon is the whole item, so it can't be turned off.
            optionRow("Heron icon", "Show the Heron icon before the items", greyed: alone ? "Turn on at least one item to hide the icon" : nil) {
                SettingsSwitch(title: "Show the Heron icon", isOn: Binding(get: { settings.showsIcon }, set: { settings.showIcon = $0 }))
            }
            optionRow("Colour", "Metric colours, or the menu bar’s own ink", greyed: Greyed.colour(selected), stacked: true) {
                CompactSegments(title: "Colour", selection: $settings.colourMode, options: [(.monochrome, "Monochrome"), (.metric, "Metric")], size: 12)
            }
            optionRow("Spacing", "Room between items", stacked: true) {
                CompactSegments(title: "Spacing", selection: $settings.spacing, options: MenuBarSpacing.allCases.map { ($0, $0.title) }, size: 12)
            }
            optionRow(
                "Red warnings", "Red from \(hot), busy for a minute, fans near max, nearly full, low, or an AI limit running low",
                greyed: Greyed.warnings(selected)
            ) {
                SettingsSwitch(title: "Turn values red when something needs a look", isOn: $settings.warnRed)
            }
            optionRow("Labels", "Beside the value, or stacked above it", greyed: Greyed.labels(selected, style), last: true, stacked: true) {
                CompactSegments(title: "Labels", selection: $settings.menuLabelPlacement, options: [(.beside, "Beside"), (.above, "Above")], size: 12)
            }
        }
        .padding(.horizontal, 22).padding(.vertical, 4)
        .paperSheet(Theme.sheet)
    }

    /// One whole-item option. `greyed`: why it does nothing for the selected item, shown in place
    /// of its note; the row fades and can't be changed.
    private func optionRow<Control: View>(
        _ title: String, _ note: String, greyed: String? = nil, last: Bool = false, stacked: Bool = false, @ViewBuilder control: () -> Control
    ) -> some View {
        // A segmented control goes under its words: beside them, in half the page, it squeezed
        // the words into a column a word wide.
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 16))
        return layout {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .semibold)).fixedSize()
                Text(greyed ?? note).font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control().disabled(greyed != nil)
        }
        .padding(.vertical, 12)
        .opacity(greyed == nil ? 1 : 0.45)
        .overlay(alignment: .bottom) { if !last { DashedRule() } }
        .accessibilityElement(children: .contain)
    }

    // MARK: The items

    private var itemList: some View {
        let shown = settings.menuItems.filter(\.enabled).count
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                SettingsCaption("Items · in menu bar order")
                Spacer(minLength: 8)
                Text("\(shown) shown").font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
            .padding(.bottom, 6)
            ForEach(settings.menuItems) { itemRow($0) }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .paperSheet(Theme.sheet)
        // A drag let go outside the list never drops: the next move over the list clears its fade.
        .dragReorderList(dragging: $dragging, over: $over)
    }

    private func itemRow(_ item: MenuItemConfig) -> some View {
        let kind = item.kind
        let on = kind == selected
        let order = settings.menuItems.map(\.kind)
        return HStack(spacing: 10) {
            GripDots()
            Button {
                selected = kind
            } label: {
                HStack(spacing: 10) {
                    HeronIconView(kind.glyph, size: 18).foregroundStyle(kind.tint).frame(width: 18, height: 18)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(kind.title).font(.system(size: 14, weight: .semibold))
                        Text(Self.subtitle(item, style: settings.style(of: kind), ai: settings.aiUsage)).font(.system(size: 12)).foregroundStyle(Theme.muted)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 34)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(on ? .isSelected : [])
            SettingsSwitch(
                title: "Show \(kind.title) in the menu bar",
                isOn: Binding(
                    get: { settings.isShown(kind) },
                    set: {
                        settings.setShown(kind, $0); selected = kind
                    }))
        }
        .padding(.horizontal, 6).padding(.vertical, 5)
        .background { if on { PaperWell(radius: Paper.radius) } }
        .help("Drag to reorder, or select it and press ⌥⌘↑ or ⌥⌘↓")
        .dragReorder(kind, payload: kind.rawValue, dragging: $dragging, over: $over) { from, to in
            settings.moveItem(from, onto: to); selected = from
        }
        .contextMenu {
            Button("Move Up") { step(kind, by: -1) }.disabled(order.first == kind)
            Button("Move Down") { step(kind, by: 1) }.disabled(order.last == kind)
        }
        .accessibilityAction(named: "Move up") { step(kind, by: -1) }
        .accessibilityAction(named: "Move down") { step(kind, by: 1) }
    }

    /// The row's second line: the item's look, "· no label", "Hidden · …".
    /// AI usage: which limits ("Most urgent · up to 3", "2 chosen limits", "Icon only").
    static func subtitle(_ item: MenuItemConfig, style: MenuItemStyle, ai: AIUsageSettings = AIUsageSettings()) -> String {
        var text: String
        switch (item.kind, style) {
        case (.ai, _):
            switch ai.menuMode {
            case .mostUrgent: text = ai.menuCount == 0 ? "Icon only" : "Most urgent · up to \(ai.menuCount)"
            case .chosen: text = ai.menuChosen.count == 1 ? "1 chosen limit" : "\(ai.menuChosen.count) chosen limits"
            }
        case (.temperature, .hottest): text = "Hottest sensor"
        case (.temperature, _): text = "\(item.kind.title(of: style)) sensor"
        default: text = item.kind.title(of: style)
        }
        if item.kind.label(of: style) != nil, !item.label { text += " · no label" }
        return item.enabled ? text : "Hidden · " + text
    }

    private func step(_ kind: MenuItemKind, by offset: Int) {
        let order = settings.menuItems.map(\.kind)
        guard let i = order.firstIndex(of: kind), order.indices.contains(i + offset) else { return }
        settings.moveItem(kind, onto: order[i + offset])
    }

    /// ⌥⌘↑ and ⌥⌘↓ move the selected item: the keyboard's way to reorder.
    private var reorderShortcuts: some View {
        ZStack {
            Button("Move \(selected.title) up") { step(selected, by: -1) }.keyboardShortcut(.upArrow, modifiers: [.command, .option])
            Button("Move \(selected.title) down") { step(selected, by: 1) }.keyboardShortcut(.downArrow, modifiers: [.command, .option])
        }
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: The selected item

    private func detail(dark: Bool) -> some View {
        let kind = selected
        let style = settings.style(of: kind)
        let shown = settings.isShown(kind)
        let rows = optionRows(kind, style)
        return VStack(alignment: .leading, spacing: 10) {
            SettingsCaption("Selected item")
            Text(kind.title).font(Theme.display(22)).lineLimit(1)
            Text("\(hint(kind)) · \(shown ? "In the menu bar" : "Hidden")").font(.system(size: 13)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if kind == .ai {
                // Which limits show and how (SettingsMenuBarAI.swift).
                AIMenuBarOptions(dark: dark, shown: shown)
            } else {
                showsAs(kind, style)
                VStack(spacing: 0) {
                    ForEach(rows) { optionRow($0) }
                }
            }
        }
        .padding(.horizontal, 22).padding(.vertical, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperSheet(Theme.sheet)
    }

    /// "SHOWS AS" with the item's label switch at the right (greyed with its reason for a look
    /// without one), then a chip per look, the chosen one navy.
    @ViewBuilder private func showsAs(_ kind: MenuItemKind, _ style: MenuItemStyle) -> some View {
        let segment = MenuBarSegment(kind: kind, style: style, snapshot: monitor.snapshot, history: monitor.history, settings: settings)
        let labelled = kind.label(of: style) != nil
        let why = kind == .battery ? "No label: Battery shows its icon" : "No label for this look"
        HStack(spacing: 8) {
            if kind.styles.count > 1 { SettingsCaption("Shows as") }
            Spacer(minLength: 8)
            Text(labelled ? (segment.labelWord.isEmpty ? "Label" : "Label “\(segment.labelWord)”") : "No label").font(.system(size: 12)).foregroundStyle(Theme.muted)
                .lineLimit(1)
            SettingsSwitch(title: "Show the label of \(kind.title)", isOn: Binding(get: { labelled && settings.showsLabel(kind) }, set: { settings.setLabel(kind, $0) }))
                .disabled(!labelled)
        }
        .opacity(labelled ? 1 : 0.45)
        .help(labelled ? "" : why)
        .padding(.top, 6)
        if kind.styles.count > 1 {
            ChipFlow(spacing: 8) {
                ForEach(kind.styles, id: \.self) { look in
                    let chosen = look == style
                    Button {
                        settings.setStyle(kind, look)
                    } label: {
                        Text(kind.title(of: look)).font(.system(size: 13, weight: chosen ? .semibold : .regular)).lineLimit(1)
                            .foregroundStyle(chosen ? Color.white : Color.primary)
                            .padding(.horizontal, 14).frame(height: 34)
                            .paperSheet(chosen ? Theme.navy : Theme.sheet, lifted: !chosen)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("How \(kind.title) shows in the menu bar")
        }
    }

    /// The line under the selected item's name, with this Mac's numbers where they help.
    private func hint(_ kind: MenuItemKind) -> String {
        let s = monitor.snapshot
        switch kind {
        case .cpu: return "How busy the processor is"
        case .gpu: return "How busy the graphics processor is"
        case .memory: return s.memory.map { "How much of the \(Format.bytes($0.total)) is in use" } ?? "How much memory is in use"
        case .temperature: return "The hottest sensor, or one you pick"
        case .network: return "Download and upload speed"
        case .disk: return s.rootVolume.map { "Space on \($0.name)" } ?? "Space on the startup disk"
        case .fans: return "How fast the fans spin"
        case .battery: return s.battery?.chargeLimit.map { "Charge, with the \(Format.percent($0)) limit marked" } ?? "Charge"
        case .ai: return "The AI limits you choose"
        }
    }

    /// One of the selected item's options.
    struct OptionRow: Identifiable {
        enum Control { case units, info(String) }
        var title: String
        var hint: String
        var control: Control
        var id: String { title }
    }

    /// The selected item's own options: the network's units, and what Heron reads for it right
    /// now. Its label is the switch beside Shows as; nothing that applies to every item.
    private func optionRows(_ kind: MenuItemKind, _ style: MenuItemStyle) -> [OptionRow] {
        let s = monitor.snapshot
        var rows: [OptionRow] = []
        if kind == .temperature, style == .hottest, let name = SensorSummary.hottestName(in: s), let celsius = SensorSummary.value(.hottest, in: s) {
            rows.append(
                OptionRow(
                    title: "Hottest right now", hint: "Changes as your Mac works. The overview names the exact sensor.",
                    control: .info("\(name) · \(Format.temperature(celsius, unit: settings.temperatureUnit))")))
        }
        if kind == .network {
            rows.append(OptionRow(title: "Units", hint: "Bytes like Finder, or bits like your internet plan", control: .units))
        }
        if kind == .disk, let root = s.rootVolume {
            rows.append(OptionRow(title: "Disk", hint: "Your startup disk", control: .info(root.name)))
        }
        if kind == .fans, let average = FanSummary.rpm(s.fans) {
            // "2,567 · 2,779 rpm": the unit once.
            let value =
                s.fans.count <= 2
                ? s.fans.map { Format.rpm($0.rpm).replacingOccurrences(of: " rpm", with: "") }.joined(separator: " · ") + " rpm"
                : "\(s.fans.count) fans · \(Format.rpm(average))"
            rows.append(OptionRow(title: "Fans right now", hint: "The menu bar shows their average; percent is of each fan’s maximum", control: .info(value)))
        }
        if kind == .battery, let b = s.battery, b.present, let limit = b.chargeLimit {
            let held = !b.isCharging && b.percent >= limit - 0.01
            rows.append(
                OptionRow(
                    title: "Charge limit", hint: "The tick on the icon marks the limit set in macOS",
                    control: .info(held ? "Held at \(Format.percent(limit))" : Format.percent(limit))))
        }
        return rows
    }

    private func optionRow(_ row: OptionRow) -> some View {
        @Bindable var settings = settings
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).font(.system(size: 14, weight: .semibold))
                Text(row.hint).font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            switch row.control {
            case .units:
                CompactSegments(title: "Units", selection: $settings.networkInBits, options: [(false, "Bytes"), (true, "Bits")], size: 12)
            case .info(let value):
                Text(value).font(.system(size: 13, weight: .semibold)).monospacedDigit().lineLimit(1).fixedSize()
            }
        }
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .overlay(alignment: .top) { DashedRule() }
    }
}

extension MenuItemKind {
    /// The item's glyph in Settings › Menu bar's list: its overview section's, fans their own.
    var glyph: HeronIcon {
        switch self {
        case .cpu: return .cpu
        case .gpu: return .gpu
        case .memory: return .memory
        case .network: return .network
        case .disk: return .disk
        case .temperature: return .sensors
        case .fans: return .fan
        case .battery: return .battery
        case .ai: return .ai
        }
    }

    /// The glyph's colour in that list: the section colour, the text colour for disk.
    var tint: Color {
        switch self {
        case .cpu: return Theme.cpu
        case .gpu: return Theme.gpu
        case .memory, .battery: return Theme.memory
        case .network: return Theme.network
        case .disk: return .primary
        case .temperature, .fans: return Theme.fan
        case .ai: return Theme.ai
        }
    }
}

/// Chips that wrap onto the next line when the row is full.
struct ChipFlow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(proposal.width ?? .infinity, subviews)
        let width = rows.map { $0.width }.max() ?? 0
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(bounds.width, subviews) {
            var x = bounds.minX
            for i in row.items {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> [(items: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(items: [Int], width: CGFloat, height: CGFloat)] = []
        var current: (items: [Int], width: CGFloat, height: CGFloat) = ([], 0, 0)
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            let needed = current.items.isEmpty ? size.width : current.width + spacing + size.width
            if needed > width, !current.items.isEmpty {
                rows.append(current)
                current = ([i], size.width, size.height)
            } else {
                current = (current.items + [i], needed, max(current.height, size.height))
            }
        }
        if !current.items.isEmpty { rows.append(current) }
        return rows
    }
}
