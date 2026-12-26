import HeronCore
import SwiftUI

// MARK: - Menu Bar

/// The real menu bar item, live, before the clock, on a light or dark strip of menu bar: Settings ›
/// Menu Bar's preview and the first run's. A wider item than the strip shrinks to fit it.
/// `hot`: drawn from `MenuBarPane.hot` readings (the page's Normal | Hot preview).
/// `selection`: on the Menu bar page each part is a button that picks it for editing.
/// `only`: these items alone, each ringed (a hardware page's Settings side); a click still picks.
struct MenuBarStrip: View {
    var dark: Bool
    var height: CGFloat = 32
    var hot = false
    var selection: Binding<MenuItemKind>?
    var only: [MenuItemKind]?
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
        HStack(spacing: 18) {
            if let only, !label.segments.contains(where: { only.contains($0.kind) }) {
                Text("Not in the menu bar").font(.system(size: 12)).opacity(0.7).lineLimit(1)
                Spacer(minLength: 0)
            } else if let selection {
                parts(label, selection, ink: ink)
            } else {
                let preview = MenuBarRenderer.image(for: label)
                Spacer(minLength: 0)
                Image(nsImage: preview)
                    .renderingMode(preview.isTemplate ? .template : .original)
                    .resizable().interpolation(.high).scaledToFit()
                    .frame(maxWidth: preview.size.width, maxHeight: preview.size.height)
                    .foregroundStyle(ink)
                    .accessibilityLabel("Menu bar preview: \(label.spokenValue)")
            }
            HStack(spacing: 8) {
                Text(Date(), format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                Text(Date(), format: .dateTime.hour().minute())
            }
            .font(.system(size: 13, weight: .medium)).monospacedDigit().fixedSize()
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 14)
        .frame(height: height)
        .background(MenuBarPane.barColor(dark), in: RoundedRectangle(cornerRadius: 5))
    }

    /// The item's parts, each drawn alone and spaced as in the menu bar, the picked one ringed. All
    /// shrink by the same share when together they are wider than the strip.
    private func parts(_ label: MenuBarLabel, _ selection: Binding<MenuItemKind>, ink: Color) -> some View {
        let gap = settings.spacing.gap
        let glyph = label.showsIcon && only == nil ? MenuBarRenderer.image(HeronGlyph(ink: ink).frame(width: 16, height: 16), scale: NSScreen.main?.backingScaleFactor ?? 2) : nil
        let drawn = label.segments.filter { only?.contains($0.kind) ?? true }.map { segment in
            var part = segment
            part.ink = ink
            return (kind: segment.kind, spoken: segment.spokenValue, image: MenuBarRenderer.image(of: part))
        }
        let widths = drawn.map(\.image.size.width) + (glyph.map { [$0.size.width] } ?? [])
        let total = widths.reduce(0, +) + gap * CGFloat(max(0, widths.count - 1))
        return GeometryReader { room in
            // 6 pt at each end for the ring.
            let share = min(1, max(0, room.size.width - 12) / max(1, total))
            HStack(spacing: gap * share) {
                if let glyph {
                    Image(nsImage: glyph).resizable().interpolation(.high)
                        .frame(width: glyph.size.width * share, height: glyph.size.height * share)
                        .accessibilityLabel("Heron icon")
                }
                ForEach(drawn, id: \.kind) { part in
                    let on = only != nil || selection.wrappedValue == part.kind
                    Button {
                        selection.wrappedValue = part.kind
                    } label: {
                        Image(nsImage: part.image).resizable().interpolation(.high)
                            .frame(width: part.image.size.width * share, height: part.image.size.height * share)
                            .background {
                                if on {
                                    let ring = Theme.resolved(Theme.Palette.navyText, dark: dark)
                                    RoundedRectangle(cornerRadius: 5).fill(ring.opacity(0.14))
                                        .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(ring, lineWidth: 1.5) }
                                        .padding(.horizontal, -min(6, gap / 2 + 1)).padding(.vertical, -7)
                                }
                            }
                            .padding(.vertical, 7)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Edit \(part.kind.title)")
                    .accessibilityLabel("Edit \(part.kind.title)").accessibilityValue(part.spoken)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(only == nil ? "Your menu bar" : "In your menu bar")
    }
}

/// Settings › Menu Bar (the Heron window's Menu bar page): the whole item live on a strip of menu
/// bar, light or dark, normal or hot (a preview only), which stays at the top and picks the item
/// you click; the items in two groups, in the menu bar and hidden (drag within or between them, or
/// switch); beside them the selected item's looks, drawn, and its own options; and under both the
/// options every item shares.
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
    /// The group whose caption a drag is on: true for "In the menu bar".
    @State private var overGroup: Bool?

    /// `dragging`, `over` and `hot`: a drag under way and the hot preview, for heron-snap.
    public init(selected: MenuItemKind = .cpu, dragging: MenuItemKind? = nil, over: MenuItemKind? = nil, hot: Bool = false) {
        _selected = State(initialValue: selected)
        _dragging = State(initialValue: dragging)
        _over = State(initialValue: over)
        _hotPreview = State(initialValue: hot)
    }

    public var body: some View {
        let dark = darkStrip ?? (colorScheme == .dark)
        VStack(alignment: .leading, spacing: 14) {
            PageHeading(label: "Customize", title: "Menu bar") { EmptyView() }
            stripCard(dark: dark)
                // Stays at the top while the page scrolls under it.
                .visualEffect { content, proxy in content.offset(y: max(0, -proxy.frame(in: .scrollView).minY)) }
                .zIndex(1)
            HStack(alignment: .top, spacing: 14) {
                itemList.frame(width: Self.listWidth)
                detail(dark: dark)
            }
            .fixedSize(horizontal: false, vertical: true)
            allItems
        }
        .background { reorderShortcuts }
    }

    static let listWidth: CGFloat = 290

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
                SettingsCaption("Your menu bar")
                ViewThatFits(in: .horizontal) {
                    Text("Click an item to edit it").font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize()
                    EmptyView()
                }
                Spacer(minLength: 0)
                CompactSegments(title: "Preview a normal or a hot Mac", selection: $hotPreview, options: [(false, "Normal"), (true, "Hot")], size: 12)
                CompactSegments(
                    title: "Preview on a light or dark menu bar", selection: Binding(get: { dark }, set: { darkStrip = $0 }),
                    options: [(false, "Light"), (true, "Dark")], size: 12)
            }
            MenuBarStrip(dark: dark, height: 44, hot: hotPreview, selection: $selected)
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .paperSheet(Theme.sheet)
    }

    /// What an option for all items leaves out: a line under the selected item's own options.
    enum Exempt {
        /// Colour: metric colours, or the menu bar's ink. AI usage colours its limits by provider.
        static func colour(_ kind: MenuItemKind) -> String? {
            kind == .ai || Theme.Palette.pair(for: kind.color) != nil ? nil : "Colour: \(kind.title) always uses the menu bar’s own ink."
        }

        /// Red warnings: never for the network.
        static func warnings(_ kind: MenuItemKind) -> String? {
            kind == .network ? "Red warnings: a fast transfer is never a problem, so Network never turns red." : nil
        }

        static func note(_ kind: MenuItemKind) -> String? {
            let notes = [colour(kind), warnings(kind)].compactMap { $0 }
            return notes.isEmpty ? nil : notes.joined(separator: " ")
        }
    }

    // MARK: All items

    /// The look every item shares, in one row that wraps in a narrow window.
    private var allItems: some View {
        @Bindable var settings = settings
        let alone = settings.shownItems.isEmpty
        // Every case `MenuBarSegment.isWarning` turns red for, the temperature in the user's unit.
        let hot = Format.temperature(Warnings.hotCelsius, unit: settings.temperatureUnit)
        return VStack(alignment: .leading, spacing: 10) {
            SettingsCaption("All items")
            WrapLayout(spacing: 28, lineSpacing: 14) {
                cell("Colour") {
                    CompactSegments(title: "Colour", selection: $settings.colourMode, options: [(.monochrome, "Monochrome"), (.metric, "Metric")], size: 12)
                }
                cell("Spacing") {
                    CompactSegments(title: "Spacing", selection: $settings.spacing, options: MenuBarSpacing.allCases.map { ($0, $0.title) }, size: 12)
                }
                cell("Labels") {
                    CompactSegments(title: "Labels", selection: $settings.menuLabelPlacement, options: [(.beside, "Beside"), (.above, "Above")], size: 12)
                }
                // With nothing shown the icon is the whole item, so it can't be turned off.
                cell("Heron icon") {
                    SettingsSwitch(title: "Show the Heron icon", isOn: Binding(get: { settings.showsIcon }, set: { settings.showIcon = $0 }))
                        .disabled(alone)
                }
                .opacity(alone ? 0.45 : 1)
                .help(alone ? "Turn on at least one item to hide the icon" : "Show the Heron icon before the items")
                cell("Red warnings") {
                    HStack(spacing: 10) {
                        SettingsSwitch(title: "Turn values red when something needs a look", isOn: $settings.warnRed)
                        Text("From \(hot), busy for a minute, fans near max, nearly full, low, or an AI limit running low")
                            .font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                            .frame(width: 250, alignment: .leading)
                    }
                }
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperSheet(Theme.sheet)
    }

    /// One option for all items: its name over its control.
    private func cell<Control: View>(_ title: String, @ViewBuilder control: () -> Control) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.system(size: 12, weight: .semibold))
            control().frame(minHeight: 30)
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: The items

    private var itemList: some View {
        let shown = settings.menuItems.filter(\.enabled), hidden = settings.menuItems.filter { !$0.enabled }
        return VStack(alignment: .leading, spacing: 0) {
            groupCaption("In the menu bar", count: shown.count, shown: true)
            ForEach(shown) { itemRow($0) }
            if shown.isEmpty {
                Text("Only the Heron icon shows. Turn on an item, or drag it here.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 6).padding(.bottom, 8)
            }
            DashedRule().padding(.top, 6)
            groupCaption("Hidden", count: hidden.count, shown: false).padding(.top, 4)
            ForEach(hidden) { itemRow($0) }
        }
        .padding(.horizontal, 10).padding(.vertical, 12)
        .frame(maxHeight: .infinity, alignment: .top)
        .paperSheet(Theme.sheet)
        // A drag let go outside the list never drops: the next move over the list clears its fade.
        .dragReorderList(dragging: $dragging, over: $over)
    }

    /// A group's name and count. An item dropped on it goes first in that group.
    private func groupCaption(_ title: String, count: Int, shown: Bool) -> some View {
        HStack(alignment: .firstTextBaseline) {
            SettingsCaption(title)
            Spacer(minLength: 8)
            Text("\(count)").font(.system(size: 12)).foregroundStyle(Theme.muted).monospacedDigit()
        }
        .padding(.horizontal, 6).padding(.vertical, 6)
        .dragReorderGroup(shown, dragging: $dragging, over: $overGroup) { kind in
            settings.placeItem(kind, before: nil, shown: shown); selected = kind
        }
    }

    private func itemRow(_ item: MenuItemConfig) -> some View {
        let kind = item.kind
        let on = kind == selected
        let order = settings.menuItems.filter { $0.enabled == item.enabled }.map(\.kind)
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
                            .lineLimit(1)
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
        .padding(.horizontal, 6).padding(.vertical, 4)
        .background { if on { PaperWell(radius: Paper.radius) } }
        .overlay { if on { RoundedRectangle(cornerRadius: Paper.radius).strokeBorder(Theme.navyText, lineWidth: 1.5) } }
        .help("Drag to reorder, or select it and press ⌥⌘↑ or ⌥⌘↓")
        .dragReorder(kind, payload: kind.rawValue, dragging: $dragging, over: $over) { from, to in
            // Onto a row of the other group: it goes there, before that row.
            if settings.isShown(from) == settings.isShown(to) {
                settings.moveItem(from, onto: to)
            } else {
                settings.placeItem(from, before: to, shown: settings.isShown(to))
            }
            selected = from
        }
        .contextMenu {
            Button("Move Up") { step(kind, by: -1) }.disabled(order.first == kind)
            Button("Move Down") { step(kind, by: 1) }.disabled(order.last == kind)
        }
        .accessibilityAction(named: "Move up") { step(kind, by: -1) }
        .accessibilityAction(named: "Move down") { step(kind, by: 1) }
    }

    /// The row's second line: the item's look, "· no label". AI usage: "2 limits", "Icon only".
    static func subtitle(_ item: MenuItemConfig, style: MenuItemStyle, ai: AIUsageSettings = AIUsageSettings()) -> String {
        var text: String
        switch (item.kind, style) {
        case (.ai, _):
            switch ai.menuChosen.count {
            case 0: text = "Icon only"
            case 1: text = "1 limit"
            case let n: text = "\(n) limits"
            }
        case (.temperature, .hottest): text = "Hottest sensor"
        case (.temperature, _): text = "\(item.kind.title(of: style)) sensor"
        default: text = item.kind.title(of: style)
        }
        if item.kind.label(of: style) != nil, !item.label { text += " · no label" }
        return text
    }

    /// Up or down inside its own group.
    private func step(_ kind: MenuItemKind, by offset: Int) {
        let shown = settings.isShown(kind)
        let order = settings.menuItems.filter { $0.enabled == shown }.map(\.kind)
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
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                HeronIconView(kind.glyph, size: 20).foregroundStyle(kind.tint).frame(width: 36, height: 36).background(PaperWell(radius: 7))
                VStack(alignment: .leading, spacing: 0) {
                    Text(kind.title).font(Theme.display(20)).lineLimit(1)
                    Text(hint(kind) + (shown ? "" : " · Hidden")).font(.system(size: 12)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if kind == .ai {
                // Which limits show and how (SettingsMenuBarAI.swift).
                AIMenuBarOptions()
            } else {
                showsAs(kind, style, dark: dark)
                VStack(spacing: 0) {
                    labelRow(kind, style)
                    ForEach(rows) { optionRow($0) }
                }
            }
            if let note = Exempt.note(kind) {
                Spacer(minLength: 0)
                Text(note).font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .paperSheet(Theme.sheet)
    }

    /// "SHOWS AS": a tile per look, drawn as the menu bar draws it, the chosen one ringed and ticked.
    private func showsAs(_ kind: MenuItemKind, _ style: MenuItemStyle, dark: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsCaption("Shows as")
            MenuBarLooks(kind: kind, dark: dark, hot: hotPreview, columns: [GridItem(.adaptive(minimum: 126), spacing: 10)]) { settings.setStyle(kind, $0) }
        }
    }

    /// The item's own label, for a look that has one.
    @ViewBuilder private func labelRow(_ kind: MenuItemKind, _ style: MenuItemStyle) -> some View {
        if let label = kind.label(of: style) {
            let word = MenuBarSegment(kind: kind, style: style, snapshot: monitor.snapshot, history: monitor.history, settings: settings).labelWord
            let place = label == .bar ? "Always over the bar" : settings.menuLabelPlacement == .above ? "Above the value (Labels, below)" : "Beside the value (Labels, below)"
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(word.isEmpty ? "Label" : "Label “\(word)”").font(.system(size: 14, weight: .semibold))
                    Text(place).font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                SettingsSwitch(title: "Show the label of \(kind.title)", isOn: Binding(get: { settings.showsLabel(kind) }, set: { settings.setLabel(kind, $0) }))
            }
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            .overlay(alignment: .top) { DashedRule() }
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
    /// now. Its label has a row of its own; nothing that applies to every item.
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

/// An item's looks, a tile each, drawn as the menu bar draws it, the chosen one ringed and ticked:
/// the Menu bar page's "Shows as" and a hardware page's Settings side.
struct MenuBarLooks: View {
    var kind: MenuItemKind
    var dark: Bool
    var hot = false
    var columns: [GridItem]
    /// The tile's strip of menu bar.
    var height: CGFloat = 58
    /// No look is marked: the item is not in the menu bar.
    var off = false
    var pick: (MenuItemStyle) -> Void
    @Environment(AppSettings.self) private var settings
    @Environment(Monitor.self) private var monitor

    var body: some View {
        let style = settings.style(of: kind)
        // The looks this Mac can draw (percent of maximum needs a fan that reports it), the chosen
        // one always among them.
        let looks = kind.styles.filter { $0 == style || MenuBarLabel.hasSource(kind, style: $0, in: monitor.snapshot) }
        LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
            ForEach(looks, id: \.self) { tile($0, chosen: $0 == style && !off) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("How \(kind.title) shows in the menu bar")
    }

    private func tile(_ look: MenuItemStyle, chosen: Bool) -> some View {
        let snapshot = hot ? MenuBarPane.hot(monitor.snapshot) : monitor.snapshot
        let segment = MenuBarSegment(
            kind: kind, style: look, snapshot: snapshot, history: monitor.history, settings: MenuBarLabel.observe(settings), ink: MenuBarPane.ink(dark), dark: dark)
        let drawable = MenuBarLabel.hasSource(kind, style: look, in: snapshot)
        let image = MenuBarRenderer.image(of: segment)
        return Button {
            pick(look)
        } label: {
            VStack(spacing: 0) {
                ZStack {
                    MenuBarPane.barColor(dark)
                    if drawable {
                        // A little larger than life; a wide look shrinks to its tile.
                        Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                            .frame(maxWidth: image.size.width * 1.25, maxHeight: image.size.height * 1.25)
                            .padding(.horizontal, 8)
                    } else {
                        Text("Not on this Mac").font(.system(size: 11)).foregroundStyle(MenuBarPane.ink(dark).opacity(0.8))
                    }
                }
                .frame(height: height)
                HStack(spacing: 6) {
                    Text(kind.title(of: look)).font(.system(size: 12, weight: chosen ? .bold : .medium)).lineLimit(1).minimumScaleFactor(0.85)
                    Spacer(minLength: 0)
                    if chosen {
                        Image(systemName: "checkmark").font(.system(size: 8, weight: .heavy)).foregroundStyle(.white)
                            .frame(width: 14, height: 14).background(Circle().fill(Theme.navy))
                    }
                }
                .padding(.horizontal, 10).frame(height: 30)
            }
            .background(Theme.sheet)
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(chosen ? Theme.navyText : Theme.rule, lineWidth: chosen ? 2 : 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(kind.title(of: look))
        .accessibilityAddTraits(chosen ? .isSelected : [])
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
