import HeronCore
import SwiftUI

// A hardware page's Settings side ("Hardware pages" boards): the three places its part shows, in the
// order a click opens them: the menu bar item, the card in the dropdown, the panel beside the card.
// Each says where it is, is drawn live, and has its own switch and options. The menu bar item and the
// card are the settings of the Menu bar page and Overview's Edit, written the same way. AI usage has
// its own Settings side (`AICardOptions`).

extension HeronPage {
    /// The AppSettings keys that only this hardware page's Settings side has a control for.
    static func optionKeys(_ part: OverviewPart) -> [String] {
        switch part {
        case .cpu: return ["showCores", "showCPUProcesses"]
        case .memory: return ["showMemoryProcesses"]
        case .network: return ["networkInBits", "showPublicIP"]
        case .disk: return ["hideDiskImages"]
        case .sensors: return ["sensorCard", "sensorCardFans", "nameHottest", "hideUnknownSensors"]
        case .gpu, .battery, .ai: return []
        }
    }

    /// The menu bar items a hardware page has: its own; Sensors & fans has two.
    static func menuItems(_ part: OverviewPart) -> [MenuItemKind] {
        switch part {
        case .cpu: return [.cpu]
        case .gpu: return [.gpu]
        case .memory: return [.memory]
        case .disk: return [.disk]
        case .network: return [.network]
        case .battery: return [.battery]
        case .sensors: return [.temperature, .fans]
        case .ai: return [.ai]
        }
    }
}

struct PageOptions: View {
    var part: OverviewPart
    var snapshot: Snapshot
    /// The page's content width.
    var width: CGFloat
    var links: PageLinks
    @Environment(AppSettings.self) private var settings
    @Environment(Monitor.self) private var monitor
    @Environment(AIUsageService.self) private var ai: AIUsageService?
    @Environment(\.colorScheme) private var colorScheme

    /// The three places go side by side from this width; narrower, one over the other, each with its
    /// preview at the left.
    static let sideBySide: CGFloat = 900
    static let spacing: CGFloat = 14
    private static let inset: CGFloat = 18

    private var wide: Bool { width >= Self.sideBySide }
    /// The room of a preview, and of the controls: a column's, or half a row's.
    private var column: CGFloat {
        wide ? (width - 2 * Self.spacing) / 3 - 2 * Self.inset : (width - 2 * Self.inset - Self.inset) / 2
    }
    /// How large the card and the panel are drawn.
    private var scale: CGFloat { min(0.9, max(0.3, column / PopoverView.width)) }
    /// In a column the panel is drawn smaller, under its options: whole at the window's opening size.
    private var panelScale: CGFloat { wide ? min(0.72, scale) : scale }

    var body: some View {
        if wide {
            WeightedColumns(weights: [1, 1, 1], spacing: Self.spacing) {
                menuBar; card; panel
            }
            .fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(spacing: Self.spacing) {
                menuBar; card; panel
            }
        }
    }

    // MARK: 1. The menu bar

    private var items: [MenuItemKind] { HeronPage.menuItems(part).filter { kind in kind.styles.contains { MenuBarLabel.hasSource(kind, style: $0, in: snapshot) } } }

    private var menuBar: some View {
        let dark = colorScheme == .dark
        return place(1, "Menu bar", "At the top of the screen, always visible") {
            if items.count == 1, let kind = items.first { itemSwitch(kind) }
        } preview: {
            // A click on an item opens it on the Menu bar page, as a click there selects it.
            MenuBarStrip(dark: dark, height: 38, selection: Binding(get: { items.first ?? .cpu }, set: { links.menuBar($0) }), only: items)
        } controls: {
            ForEach(items) { kind in
                let shown = settings.isShown(kind)
                VStack(alignment: .leading, spacing: 8) {
                    if items.count > 1 {
                        HStack(spacing: 10) {
                            Text(kind.title).font(.system(size: 13, weight: .semibold))
                            Spacer(minLength: 8)
                            itemSwitch(kind)
                        }
                    }
                    // A look picked for a hidden item shows it: that is what the click is for.
                    MenuBarLooks(kind: kind, dark: dark, columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2), height: 42, off: !shown) { look in
                        settings.setStyle(kind, look)
                        settings.setShown(kind, true)
                    }
                    .opacity(shown ? 1 : 0.6)
                }
                .padding(.bottom, 10)
            }
        } foot: {
            foot("Colour, spacing and order", link: "Menu bar ›") { links.menuBar(items.first ?? .cpu) }
        }
    }

    private func itemSwitch(_ kind: MenuItemKind) -> some View {
        SettingsSwitch(title: "Show \(kind.title) in the menu bar", isOn: Binding(get: { settings.isShown(kind) }, set: { settings.setShown(kind, $0) }))
    }

    // MARK: 2. The dropdown card

    private var hidden: Bool { settings.isHidden(part) }
    private var hasAI: Bool { !(ai?.accounts.isEmpty ?? true) }
    /// The last card stays: an empty dropdown would only show its footer.
    private var locked: Bool {
        OverviewEdit.isLocked(part, order: settings.overviewOrder, hidden: settings.hiddenSections, snapshot: snapshot, ai: hasAI)
    }

    /// "Card 2 of 8 in the dropdown", counting the cards it draws.
    static func place(_ part: OverviewPart, in shown: [OverviewPart]) -> String {
        shown.firstIndex(of: part).map { "Card \($0 + 1) of \(shown.count) in the dropdown" } ?? "Not in the dropdown"
    }

    private var card: some View {
        let shown = OverviewSection.parts(order: settings.overviewOrder, hidden: settings.hiddenSections, snapshot: snapshot, ai: hasAI)
        return place(2, "Dropdown card", "In the list that a click on Heron opens") {
            SettingsSwitch(
                title: "Show the \(part.title) card in the dropdown", isOn: Binding(get: { !settings.isHidden(part) }, set: { if !locked || $0 { settings.setHidden(part, !$0) } })
            )
            .disabled(locked)
            .opacity(locked ? 0.45 : 1)
            .help(locked ? "At least one card stays in the dropdown" : "")
        } preview: {
            VStack(alignment: .leading, spacing: 8) {
                PopoverPiece(scale: scale) {
                    OverviewSection(snapshot: snapshot, only: part)
                        .padding(PopoverView.overviewPadding)
                        .frame(width: PopoverView.width)
                }
                .opacity(hidden ? 0.4 : 1)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("The \(part.title) card, preview")
                if hidden { note("Hidden from the dropdown and the Overview page. \(OverviewEdit.hiddenNoteOne)") }
            }
        } controls: {
            if part == .sensors { sensorCard.disabled(hidden).opacity(hidden ? 0.4 : 1) }
        } foot: {
            foot(Self.place(part, in: shown), link: "Overview ›") { links.overviewEdit() }
        }
    }

    @ViewBuilder private var sensorCard: some View {
        @Bindable var settings = settings
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Temperatures").font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 4)
                Text("\(settings.sensorCard.count) of \(SensorCardItem.limit)").font(.system(size: 12)).foregroundStyle(Theme.muted).monospacedDigit()
            }
            .padding(.bottom, 8)
            SensorCardPills(available: SensorSummary.cardItems(in: snapshot)).padding(.bottom, 4)
            // A Mac without fans has no speed to show.
            if !snapshot.fans.isEmpty {
                OptionRow(title: "Fan speed", hint: "In the title row") {
                    SettingsSwitch(title: "Show fan speed on the card", isOn: $settings.sensorCardFans)
                }
            }
            OptionRow(title: "Name the hottest", hint: SensorSummary.hottestName(in: snapshot).map { "“Hottest · \($0)”" } ?? "Its name on the card, not in the menu bar") {
                SettingsSwitch(title: "Name the hottest sensor", isOn: $settings.nameHottest)
            }
        }
    }

    // MARK: 3. The panel

    private var panel: some View {
        place(3, "Panel", "Beside the card, when you point at it", controlsFirst: true) {
            EmptyView()
        } preview: {
            VStack(alignment: .leading, spacing: 8) {
                PopoverPiece(scale: panelScale) {
                    // The unnamed sensors make a long panel: it scrolls, as the real one does.
                    CappedHeight(maxHeight: 760) {
                        ScrollView { PopoverView(kind: PopoverKind(part), snapshot: snapshot, preview: true).allowsHitTesting(false) }
                            .scrollBounceBehavior(.basedOnSize)
                    }
                    .frame(width: PopoverView.width)
                }
                .frame(maxWidth: .infinity)
                .opacity(hidden ? 0.4 : 1)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("The \(part.title) panel, preview")
                if hidden { note("Turn on the dropdown card to open it.") }
            }
        } controls: {
            panelOptions
        } foot: {
            EmptyView()
        }
    }

    @ViewBuilder private var panelOptions: some View {
        @Bindable var settings = settings
        let both = SettingsCaption("Here and on the Usage side").padding(.top, 2)
        switch part {
        case .cpu:
            both
            OptionRow(title: "Each core", hint: "A bar per core here, a ring in the panel", first: true) { SettingsSwitch(title: "Each core", isOn: $settings.showCores) }
            OptionRow(title: "Top processes", hint: "The five apps using the most CPU") { SettingsSwitch(title: "Top processes", isOn: $settings.showCPUProcesses) }
        case .memory:
            both
            OptionRow(title: "Largest apps", hint: "The five apps using the most memory", first: true) {
                SettingsSwitch(title: "Largest apps", isOn: $settings.showMemoryProcesses)
            }
        case .network:
            both
            OptionRow(title: "Public address", hint: "Adds Look up. Heron asks api.ipify.org only when you click it.", first: true) {
                SettingsSwitch(title: "Public address", isOn: $settings.showPublicIP)
            }
            SettingsCaption("Everywhere, the menu bar too").padding(.top, 10)
            OptionRow(title: "Units", hint: unitHint, first: true) {
                SettingsSegments(title: "Units", selection: $settings.networkInBits, options: [(false, "Bytes"), (true, "Bits")])
            }
        case .disk:
            both
            OptionRow(title: "Hide disk images", hint: "Installers and mounted .dmg files stay out of the list", first: true) {
                SettingsSwitch(title: "Hide disk images", isOn: $settings.hideDiskImages)
            }
        case .sensors:
            let unnamed = monitor.unnamedSensorCount
            both
            OptionRow(title: "Hide unnamed", hint: unnamed > 0 ? "\(unnamed) more, such as Tp0b" : "Sensors Heron can’t name, such as Tp0b", first: true) {
                SettingsSwitch(title: "Hide sensors without a name", isOn: $settings.hideUnknownSensors)
            }
        case .gpu, .battery, .ai: note("Shows every reading this Mac has. Nothing to set.")
        }
    }

    /// "Bytes per second, like file sizes: 31 KB/s", with this Mac's download speed.
    private var unitHint: String {
        let bits = settings.networkInBits
        let base = bits ? "Bits per second, like your internet plan" : "Bytes per second, like file sizes"
        return snapshot.network.map { "\(base): \(Format.rate($0.downBytesPerSecond, bits: bits))" } ?? base
    }

    // MARK: Parts

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
    }

    private func foot(_ text: String, link: String, go: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Text(text).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.85)
            Spacer(minLength: 0)
            Button(action: go) { Text(link).fontWeight(.semibold).foregroundStyle(Theme.navyText).contentShape(Rectangle()) }
                .buttonStyle(.plain).fixedSize()
                .accessibilityAddTraits(.isLink)
        }
        .font(.system(size: 12)).monospacedDigit()
        .padding(.top, 10)
        .overlay(alignment: .top) { DashedRule() }
    }

    /// One of the three places: its number in the order a click opens them, its name, where it is and
    /// its switch; then its preview and its controls, over one another or side by side.
    private func place(
        _ number: Int, _ title: String, _ hint: String, controlsFirst: Bool = false, @ViewBuilder toggle: () -> some View, @ViewBuilder preview: () -> some View,
        @ViewBuilder controls: () -> some View, @ViewBuilder foot: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 11) {
                Text("\(number)").font(.system(size: 12, weight: .bold)).monospacedDigit()
                    .frame(width: 22, height: 22).background(Circle().fill(Theme.stock).overlay(Circle().strokeBorder(Theme.rule, lineWidth: 1)))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(Theme.display(16)).lineLimit(1).accessibilityAddTraits(.isHeader)
                    Text(hint).font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                toggle()
            }
            .frame(minHeight: 36)
            if wide {
                if !controlsFirst { preview() }
                VStack(alignment: .leading, spacing: 0) { controls() }.frame(maxWidth: .infinity, alignment: .leading)
                if controlsFirst { preview() }
                Spacer(minLength: 0)
                foot()
            } else {
                HStack(alignment: .top, spacing: Self.inset) {
                    preview().frame(width: column, alignment: .topLeading)
                    VStack(alignment: .leading, spacing: 0) {
                        controls()
                        foot()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.horizontal, Self.inset).padding(.top, 14).padding(.bottom, 13)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .paperSheet(Theme.sheet)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

// MARK: - Previews

/// A piece of the popover at `scale`, drawn by the popover's own views on the popover's stock.
struct PopoverPiece<Content: View>: View {
    var scale: CGFloat
    @ViewBuilder var content: Content

    var body: some View {
        ScaledToSize(scale: scale) { content.scaleEffect(scale, anchor: .topLeading) }
            .background(Theme.stock, in: RoundedRectangle(cornerRadius: 6))
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.rule, lineWidth: 1) }
            .environment(nil as DetailPanels?)
    }
}

/// "In the menu bar": a piece of the popover, drawn by the popover's own views a little smaller
/// than life, on the popover's stock.
struct MenuBarPreview<Control: View, Content: View>: View {
    var note: String
    @ViewBuilder var control: Control
    @ViewBuilder var content: Content

    private static var scale: CGFloat { 0.8 }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                SettingsCaption("In the menu bar")
                Spacer(minLength: 8)
                control
            }
            .frame(minHeight: 30)
            PopoverPiece(scale: Self.scale) { content }
            Text(note).font(.system(size: 12)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 14)
        .frame(maxWidth: .infinity)
        .paperSheet(Theme.sheet)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("In the menu bar, preview")
    }
}

/// Takes the room of its content after `scaleEffect(scale, anchor: .topLeading)`, which draws
/// smaller but keeps the full size in layout.
struct ScaledToSize: Layout {
    var scale: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(.unspecified) ?? .zero
        return CGSize(width: size.width * scale, height: size.height * scale)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: .unspecified)
    }
}

/// The measures of a page being edited.
enum EditWidth {
    /// The preview goes beside the page from this width of its content.
    static let sideBySide: CGFloat = 980
    /// The preview's column.
    static let preview: CGFloat = 330
}

/// A page being edited: its own column with the menu bar preview at the right, or, in a narrow
/// window, the preview under `top` and the rest of the page below it.
struct EditLayout<Top: View, Preview: View, Rest: View>: View {
    var wide: Bool
    @ViewBuilder var top: Top
    @ViewBuilder var preview: Preview
    @ViewBuilder var rest: Rest

    var body: some View {
        if wide {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 20) {
                    top; rest
                }.frame(maxWidth: .infinity, alignment: .topLeading)
                preview.frame(width: EditWidth.preview)
            }
        } else {
            top
            preview
            rest
        }
    }
}

// MARK: - Rows

/// A title and hint that wrap in the narrow column, the control on the right.
struct OptionRow<Control: View>: View {
    var title: String
    var hint: String
    var first = false
    @ViewBuilder var control: Control

    /// Narrower than this, the words break mid-word ("Card show / s"): the control goes under them.
    static var textMinWidth: CGFloat { 150 }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                words.frame(minWidth: Self.textMinWidth, idealWidth: Self.textMinWidth, maxWidth: .infinity, alignment: .leading)
                control
            }
            VStack(alignment: .leading, spacing: 8) {
                words.frame(maxWidth: .infinity, alignment: .leading)
                control
            }
        }
        .padding(.vertical, 12)
        .overlay(alignment: .top) { if !first { DashedRule() } }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 14, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            Text(Units.keepTogether(hint)).font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Sensors & fans › Settings › Dropdown card › Temperatures: the picked temperatures first, numbered in their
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

/// Lays its views out in rows, left to right, starting a new row when the next one would not fit.
struct WrapLayout: Layout {
    var spacing: CGFloat
    /// Space between rows; `spacing` when nil.
    var lineSpacing: CGFloat?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = place(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (frame, view) in zip(place(subviews, width: bounds.width), subviews) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func place(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        var frames: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        var rowStart = 0
        for view in subviews {
            // An item wider than the row gets the row's width (and wraps), never overflows it.
            let ideal = view.sizeThatFits(.unspecified)
            let size = ideal.width > width ? view.sizeThatFits(ProposedViewSize(width: width, height: nil)) : ideal
            if x > 0, x + size.width > width {
                center(&frames, from: rowStart, height: row)
                x = 0; y += row + (lineSpacing ?? spacing); row = 0; rowStart = frames.count
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing; row = max(row, size.height)
        }
        center(&frames, from: rowStart, height: row)
        return frames
    }

    /// Centres a row's views vertically on the row (words beside 28-point pop-up buttons).
    private func center(_ frames: inout [CGRect], from start: Int, height: CGFloat) {
        for i in frames.indices where i >= start { frames[i].origin.y += (height - frames[i].height) / 2 }
    }
}
