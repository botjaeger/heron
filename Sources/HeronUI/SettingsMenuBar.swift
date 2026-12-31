import HeronCore
import SwiftUI

// MARK: - Menu Bar

/// The real menu bar item, live, before the clock, pressed into the sheet: Settings › Menu Bar's
/// preview and the first run's. A wider item than the strip shrinks to fit it.
struct MenuBarStrip: View {
    var dark: Bool
    var height: CGFloat = 32
    @Environment(AppSettings.self) private var settings
    @Environment(Monitor.self) private var monitor
    /// Optional: the first run shows this strip before the app has any AI accounts.
    @Environment(AIUsageService.self) private var ai: AIUsageService?

    var body: some View {
        let ink = MenuBarPane.ink(dark)
        // Coloured items are drawn in this strip's ink; plain ones as the template macOS tints.
        // The image is drawn outside this view's observation: `observe` reads the settings here so
        // a change redraws the strip at once, not at the next reading.
        let label = MenuBarLabel(
            snapshot: monitor.snapshot, history: monitor.history, settings: MenuBarLabel.observe(settings), ink: dark ? .white : .black, dark: dark, ai: ai)
        let preview = MenuBarRenderer.image(for: label)
        HStack(spacing: 18) {
            Spacer(minLength: 0)
            Image(nsImage: preview)
                .renderingMode(preview.isTemplate ? .template : .original)
                .resizable().interpolation(.high).scaledToFit()
                .frame(maxWidth: preview.size.width, maxHeight: preview.size.height)
                .foregroundStyle(ink)
                .accessibilityLabel("Menu bar preview: \(label.spokenValue)")
            HStack(spacing: 8) {
                Text(Date(), format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                Text(Date(), format: .dateTime.hour().minute())
            }
            .font(.system(size: 13, weight: .medium)).monospacedDigit().fixedSize()
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 14)
        .frame(height: height)
        .background(MenuBarPane.barColor(dark), in: RoundedRectangle(cornerRadius: PageMetrics.cardRadius))
        .overlay { RoundedRectangle(cornerRadius: PageMetrics.cardRadius).strokeBorder(Theme.rule, lineWidth: 1) }
    }
}

/// Settings › Menu Bar (Apple HIG boards): the whole item live; a table of the items, each with its
/// style, whether it is in the menu bar and in the dropdown, dragged into the menu bar's order; then
/// the options every item shares, and the dropdown's.
public struct MenuBarPane: View {
    @Environment(AppSettings.self) private var settings
    @Environment(Monitor.self) private var monitor
    @Environment(AIUsageService.self) private var ai: AIUsageService?
    @Environment(\.colorScheme) private var colorScheme
    /// The item ⌥⌘↑ and ⌥⌘↓ move: the last one clicked or dropped; none at first.
    @State private var selected: MenuItemKind?
    @State private var dragging: MenuItemKind?
    /// The row the dragged one would land on: the insert line is drawn over it.
    @State private var over: MenuItemKind?

    public init() {}

    /// The table's two checkbox columns.
    private static let check: CGFloat = 62

    public var body: some View {
        PageGroup("Preview") { MenuBarStrip(dark: colorScheme == .dark, height: 44) }
        VStack(alignment: .leading, spacing: 8) {
            table
            Text("The dropdown opens when you click Heron in the menu bar. Drag to change the order of the menu bar items.")
                .font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14)
        }
        .background { reorderShortcuts }
        shared
        dropdown
    }

    /// The menu bar behind the preview, light or dark.
    static func barColor(_ dark: Bool) -> Color {
        Color(nsColor: NSColor(hex: dark ? Theme.Palette.menuBarBackgrounds.dark[0] : Theme.Palette.menuBarBackgrounds.light[0]))
    }

    static func ink(_ dark: Bool) -> Color {
        Theme.resolved(Theme.Palette.menuBarInk, dark: dark)
    }

    // MARK: The items

    /// The items this Mac has a reading for; AI Usage once there is an account.
    private var kinds: [MenuItemKind] {
        settings.menuItems.map(\.kind).filter { kind in
            kind == .ai ? ai?.accounts.isEmpty == false : kind.styles.contains { MenuBarLabel.hasSource(kind, style: $0, in: monitor.snapshot) }
        }
    }

    private var table: some View {
        PageGroup("Items") {
            HStack(spacing: 10) {
                Text("Item").padding(.leading, 26)
                Spacer(minLength: 8)
                Text("Style in menu bar")
                Text("Menu bar").frame(width: Self.check)
                Text("Dropdown").frame(width: Self.check)
            }
            .font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1)
            .padding(.horizontal, 14).frame(height: 28)
            .accessibilityHidden(true)
            ForEach(kinds) { row($0) }
        }
        // A drag let go outside the list never drops: the next move over the list clears its fade.
        .dragReorderList(dragging: $dragging, over: $over)
    }

    private func row(_ kind: MenuItemKind) -> some View {
        let shown = settings.isShown(kind)
        return HStack(spacing: 10) {
            GripDots().frame(width: 16)
            Text(kind.pageTitle).font(.system(size: 13)).lineLimit(1)
            Spacer(minLength: 8)
            MenuBarStylePopUp(kind: kind).disabled(!shown)
            PaperCheckbox(title: "Show \(kind.pageTitle) in the menu bar", isOn: Binding(get: { settings.isShown(kind) }, set: { settings.setShown(kind, $0) }))
                .frame(width: Self.check)
            dropdownCheckbox(kind).frame(width: Self.check)
        }
        .padding(.horizontal, 14)
        .frame(height: 36)
        .background { if selected == kind { Theme.settingsSelection } }
        .overlay(alignment: .top) { DashedRule() }
        .contentShape(Rectangle())
        .onTapGesture { selected = selected == kind ? nil : kind }
        .dragReorder(kind, payload: kind.rawValue, dragging: $dragging, over: $over) { from, to in
            settings.moveItem(from, onto: to); selected = from
        }
        .contextMenu {
            Button("Move Up") { step(kind, by: -1) }.disabled(kinds.first == kind)
            Button("Move Down") { step(kind, by: 1) }.disabled(kinds.last == kind)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(kind.pageTitle)
        .accessibilityAddTraits(selected == kind ? .isSelected : [])
        .accessibilityAction(named: "Move up") { step(kind, by: -1) }
        .accessibilityAction(named: "Move down") { step(kind, by: 1) }
    }

    /// Whether the dropdown shows the item: its card, or for Fans the speed on the Sensors card.
    /// The last card stays: an empty dropdown would only show its footer.
    @ViewBuilder private func dropdownCheckbox(_ kind: MenuItemKind) -> some View {
        @Bindable var settings = settings
        let title = "Show \(kind.pageTitle) in the dropdown"
        if let part = kind.card {
            let locked = OverviewEdit.isLocked(
                part, order: settings.overviewOrder, hidden: settings.hiddenSections, snapshot: monitor.snapshot, ai: ai?.accounts.isEmpty == false)
            PaperCheckbox(title: title, isOn: Binding(get: { !settings.isHidden(part) }, set: { if !locked || $0 { settings.setHidden(part, !$0) } }))
                .disabled(locked)
                .help(locked ? "One card stays in the dropdown" : "")
        } else {
            let hidden = settings.isHidden(.sensors)
            PaperCheckbox(title: title, isOn: $settings.sensorCardFans)
                .disabled(hidden)
                .help(hidden ? "The fan speed is on the Temperature card, which is hidden" : "")
        }
    }

    /// Up or down among the items the table lists; ones this Mac does not have are stepped over.
    private func step(_ kind: MenuItemKind, by offset: Int) {
        guard let i = kinds.firstIndex(of: kind), kinds.indices.contains(i + offset) else { return }
        settings.moveItem(kind, onto: kinds[i + offset])
    }

    /// ⌥⌘↑ and ⌥⌘↓ move the selected item: the keyboard's way to reorder.
    private var reorderShortcuts: some View {
        ZStack {
            Button("Move the item up") { if let selected { step(selected, by: -1) } }.keyboardShortcut(.upArrow, modifiers: [.command, .option])
            Button("Move the item down") { if let selected { step(selected, by: 1) } }.keyboardShortcut(.downArrow, modifiers: [.command, .option])
        }
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: What every item shares

    private var shared: some View {
        @Bindable var settings = settings
        let alone = settings.shownItems.isEmpty
        return PageGroup("Menu Bar") {
            SettingsRow(title: "Color", first: true) {
                PaperPopUp(title: "Color", selection: $settings.colourMode, options: MenuBarColour.allCases.map { ($0, $0.title) })
            }
            SettingsRow(title: "Spacing") {
                PaperPopUp(title: "Spacing", selection: $settings.spacing, options: [MenuBarSpacing.regular, .compact, .wide].map { ($0, $0.title) })
            }
            SettingsRow(title: "Labels") {
                PaperPopUp(title: "Labels", selection: $settings.menuLabelPlacement, options: MenuLabelPlacement.allCases.map { ($0, $0.title) })
            }
            // With nothing shown the icon is the whole item, so it can't be turned off.
            SettingsRow(title: "Show the Heron icon", subtitle: alone ? "Always on while no item is in the menu bar" : nil) {
                SettingsSwitch(title: "Show the Heron icon", isOn: Binding(get: { settings.showsIcon }, set: { settings.showIcon = $0 }))
                    .disabled(alone).opacity(alone ? 0.45 : 1)
            }
            SettingsRow(title: "Show warnings in red", subtitle: "Also adds a warning symbol") {
                SettingsSwitch(title: "Show warnings in red", isOn: $settings.warnRed)
            }
        }
    }

    // MARK: The dropdown

    private var dropdown: some View {
        @Bindable var settings = settings
        let hidden = settings.isHidden(.sensors)
        return PageGroup("Dropdown") {
            SettingsRow(title: "Name the hottest sensor", subtitle: SensorSummary.hottestName(in: monitor.snapshot).map { "Such as “Hottest, \($0)”" }, first: true) {
                SettingsSwitch(title: "Name the hottest sensor", isOn: $settings.nameHottest)
            }
            SettingsRow(title: "Temperatures", subtitle: "\(settings.sensorCard.count) of \(SensorCardItem.limit), in the order you pick them", stacked: true) {
                SensorCardPills(available: SensorSummary.cardItems(in: monitor.snapshot)).padding(.bottom, 6)
            }
        }
        .disabled(hidden)
        .opacity(hidden ? 0.45 : 1)
        .help(hidden ? "The Temperature card is hidden from the dropdown" : "")
    }
}

/// An item's style: a pop-up of the looks this Mac can draw, then what else the look has: its label,
/// the network's units. AI Usage has one look; its pop-up picks the limits.
struct MenuBarStylePopUp: View {
    var kind: MenuItemKind
    @Environment(AppSettings.self) private var settings
    @Environment(Monitor.self) private var monitor
    @Environment(AIUsageService.self) private var ai: AIUsageService?

    var body: some View {
        @Bindable var settings = settings
        let style = settings.style(of: kind)
        Menu {
            if kind == .ai {
                limits
                Divider()
                Toggle("Show Limit Name", isOn: $settings.aiUsage.showLimitName)
            } else {
                // The chosen look is always among them (percent of maximum needs a fan that reports it).
                let looks = kind.styles.filter { $0 == style || MenuBarLabel.hasSource(kind, style: $0, in: monitor.snapshot) }
                Picker("Style", selection: Binding(get: { style }, set: { settings.setStyle(kind, $0) })) {
                    ForEach(looks, id: \.self) { Text(kind.title(of: $0)).tag($0) }
                }
                .pickerStyle(.inline).labelsHidden()
                // A chosen drive has its name as a label in every look.
                let labelled = kind.label(of: style) != nil || (kind == .disk && !settings.menuDrives.isEmpty)
                if labelled || kind == .network { Divider() }
                if labelled {
                    Toggle("Show Label", isOn: Binding(get: { settings.showsLabel(kind) }, set: { settings.setLabel(kind, $0) }))
                }
                if kind == .network { Toggle("Show Rates in Bits", isOn: $settings.networkInBits) }
                if kind == .disk { drives }
            }
        } label: {
            Text(kind.title(of: style))
        }
        .menuStyle(.button)
        .buttonStyle(PopUpButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Style of \(kind.pageTitle) in the menu bar")
        .accessibilityValue(kind.title(of: style))
    }

    /// The drives of the Disk item: each one that is on is its own item.
    @ViewBuilder private var drives: some View {
        let volumes = monitor.snapshot.disk?.volumes ?? []
        if volumes.count > 1 {
            Section("Drives, Each Its Own Item") {
                ForEach(volumes) { volume in
                    Toggle(
                        volume.name,
                        isOn: Binding(
                            get: { settings.isDriveInMenuBar(volume) },
                            set: { settings.setDriveInMenuBar(volume, $0, among: volumes) }))
                }
            }
        }
    }

    /// Every limit with a percentage, grouped by account; a new one goes last in the menu bar.
    @ViewBuilder private var limits: some View {
        let groups = AIMenuBarLimits.groups(ai?.lines.filter { $0.percentLeft != nil } ?? [])
        if groups.isEmpty { Text("No Limits Read Yet") }
        ForEach(groups, id: \.account.id) { group in
            Section(AIText.accountName(group.account, among: ai?.accounts ?? [])) {
                ForEach(group.lines) { line in
                    Toggle(
                        AIText.limitName(line.metric.title),
                        isOn: Binding(
                            get: { settings.aiUsage.menuChosen.contains(line.id) },
                            set: { settings.aiUsage.menuChosen = AICardOptions.chosen(settings.aiUsage.menuChosen, line.id, $0) }))
                }
            }
        }
    }
}

extension MenuItemKind {
    /// The item's name in the table: its page's word for the disk, else its own.
    var pageTitle: String { self == .disk ? OverviewPart.disk.pageTitle : title }

    /// The dropdown card that shows the item; none for the fans, which are on the Sensors card.
    var card: OverviewPart? {
        switch self {
        case .cpu: return .cpu
        case .gpu: return .gpu
        case .memory: return .memory
        case .network: return .network
        case .disk: return .disk
        case .temperature: return .sensors
        case .battery: return .battery
        case .ai: return .ai
        case .fans: return nil
        }
    }
}

/// Settings › Menu Bar › Dropdown › Temperatures: the picked temperatures first, numbered in their
/// order, then the rest with a "+". Up to five; the last one cannot be unpicked.
private struct SensorCardPills: View {
    var available: [SensorCardItem]
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let picked = settings.sensorCard
        let rest = available.filter { !picked.contains($0) }
        WrapLayout(spacing: 8) {
            ForEach(picked.filter(available.contains) + rest, id: \.self) { item in
                SensorCardPill(item: item, order: picked.firstIndex(of: item), pickedCount: picked.count) {
                    settings.sensorCard = SensorCardItem.toggled(settings.sensorCard, item)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Temperatures on the card")
    }
}

/// One pill of `SensorCardPills`. Its own view, with each value worked out apart: written as one
/// chain inside the `ForEach`, Swift 6.3 (Xcode 26) gave up type-checking it (release build,
/// 2026-11-26).
private struct SensorCardPill: View {
    var item: SensorCardItem
    /// Its place among the picked temperatures; nil when it is not on the card.
    var order: Int?
    var pickedCount: Int
    var toggle: () -> Void

    private var full: Bool { order == nil && pickedCount >= SensorCardItem.limit }
    private var mark: String { order.map { String($0 + 1) } ?? "+" }
    private var ink: Color {
        if order != nil { return .white }
        return full ? Theme.muted : Color.primary
    }
    private var markInk: Color { order == nil ? Theme.muted : .white }
    private var hint: String {
        if full { return "Up to 5 temperatures" }
        if order != nil && pickedCount == 1 { return "The card keeps at least one temperature" }
        return ""
    }
    private var spoken: String { order.map { "\($0 + 1) of \(pickedCount)" } ?? "Not shown" }
    private var traits: AccessibilityTraits { order == nil ? [] : .isSelected }

    var body: some View {
        Button(action: toggle) { label }
            .buttonStyle(.plain)
            .disabled(full)
            .help(hint)
            .accessibilityLabel(item.title)
            .accessibilityValue(spoken)
            .accessibilityAddTraits(traits)
    }

    private var label: some View {
        // The Menu bar page's chips: navy when on the card, a sheet otherwise.
        HStack(spacing: 6) {
            Text(item.title).font(.system(size: 13, weight: order == nil ? .regular : .semibold))
            Text(mark).font(.system(size: 11, weight: .bold)).monospacedDigit()
                .opacity(order == nil ? 1 : 0.85)
                .foregroundStyle(markInk)
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 12).frame(height: 30)
        .paperSheet(order == nil ? Theme.sheet : Theme.navy, lifted: false)
        .opacity(full ? 0.45 : 1)
        .contentShape(Rectangle())
    }
}
