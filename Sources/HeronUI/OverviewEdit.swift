import HeronCore
import SwiftUI

// The Overview page's Edit (Main mockup, "Settings page" boards): the tiles themselves, dragged into
// order, hidden with their switch, "Settings ›" to the page that holds them; beside them the
// popover, which has the same tiles in the same order.

/// The rules behind Edit, pure (the tests check them).
@MainActor enum OverviewEdit {
    /// Hiding a tile only takes it out of the overview.
    static let hiddenNote = "The menu bar and alerts still read them."
    /// The same for one tile, on its page's Settings side.
    static let hiddenNoteOne = "The menu bar and alerts still read it."

    /// Whether the switch may not hide `part`: it is the last tile the overview draws (Battery on a
    /// Mac without one, and AI usage without an account, are not drawn, so they never count).
    static func isLocked(_ part: OverviewPart, order: [OverviewPart], hidden: Set<OverviewPart>, snapshot: Snapshot, ai: Bool) -> Bool {
        guard !hidden.contains(part) else { return false }
        return OverviewSection.parts(order: order, hidden: hidden, snapshot: snapshot, ai: ai) == [part]
            || order.filter { !hidden.contains($0) }.count == 1
    }

    /// The order with `part` one place earlier or later among the tiles listed with it (shown or
    /// hidden); tiles of the other group, and ones this Mac does not draw, are stepped over.
    static func step(_ order: [OverviewPart], _ part: OverviewPart, by offset: Int, among group: [OverviewPart]) -> [OverviewPart] {
        guard let i = group.firstIndex(of: part), group.indices.contains(i + offset) else { return order }
        return OverviewArrange.move(order, part, onto: group[i + offset])
    }

    /// What a tile shows, under its value.
    static func hint(_ part: OverviewPart, settings: AppSettings) -> String {
        switch part {
        case .cpu: return "User and system"
        case .gpu: return "Utilisation"
        case .memory: return "Used, pressure"
        case .network: return "Download, upload"
        case .disk: return "Startup disk"
        case .sensors: return settings.sensorCard.count == 1 ? "1 temperature" : "\(settings.sensorCard.count) temperatures"
        case .ai: return "Beside Right now"
        case .battery: return "Charge, health"
        }
    }
}

/// The page's content while it is edited.
struct OverviewEditor: View {
    var snapshot: Snapshot
    /// The page's content width; 0 before it is measured.
    var width: CGFloat
    /// Opens a part's page on its Settings side ("Settings ›", a click on a card in the preview).
    var options: (OverviewPart) -> Void
    @Environment(AppSettings.self) private var settings
    @Environment(AIUsageService.self) private var ai: AIUsageService?
    @State private var dragging: OverviewPart?
    /// The tile the dragged one would land on: it is ringed.
    @State private var over: OverviewPart?
    /// The group whose caption or empty tray a drag is on: true for "In the overview".
    @State private var overGroup: Bool?
    /// The tile ⌥⌘↑ and ⌥⌘↓ move: the last one clicked, dropped or switched; none at first.
    @State private var selected: OverviewPart?

    private var hasAI: Bool { !(ai?.accounts.isEmpty ?? true) }

    var body: some View {
        EditLayout(wide: width >= EditWidth.sideBySide) {
            tiles
        } preview: {
            MenuBarPreview(note: "Same tiles, same order. Click a card for its settings, as “Customize this card…” does.") {
                EmptyView()
            } content: {
                PopoverView(kind: .overview, snapshot: snapshot, preview: true, pick: options)
            }
        } rest: {
            EmptyView()
        }
        .opacity(snapshot.awaitingReadings ? 0 : 1)
        .background { reorderShortcuts }
    }

    /// The tiles of one group, in order. A tile this Mac has no reading for is left out.
    private func group(shown: Bool) -> [OverviewPart] {
        settings.overviewOrder.filter { part in
            settings.isHidden(part) != shown && (part == .ai || AtAGlance.tile(part, snapshot, settings) != nil)
        }
    }

    // MARK: The tiles

    private var tiles: some View {
        let shown = group(shown: true), hidden = group(shown: false)
        return VStack(alignment: .leading, spacing: 10) {
            caption("In the overview", note: "Drag to reorder. At least one tile stays.", shown: true)
            grid(shown) { if let fans = AtAGlance.fansTile(snapshot) { fansTile(fans) } }
            DashedRule().padding(.top, 8)
            caption("Hidden", note: OverviewEdit.hiddenNote, shown: false)
            if hidden.isEmpty {
                Text("Turn a tile off, or drag it here.").font(.system(size: 13)).foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .overlay { RoundedRectangle(cornerRadius: Paper.radius).strokeBorder(Theme.rule, style: StrokeStyle(lineWidth: 1.5, dash: [4, 4])) }
                    .dragReorderGroup(false, dragging: $dragging, over: $overGroup) { place($0, before: nil, shown: false) }
            } else {
                grid(hidden) { EmptyView() }
            }
        }
        // A drag let go outside the tiles never drops: the next move over them clears its fade.
        .dragReorderList(dragging: $dragging, over: $over)
    }

    private func grid(_ parts: [OverviewPart], @ViewBuilder last: () -> some View) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
            ForEach(parts) { tile($0) }
            last()
        }
    }

    /// A group's name. A tile dropped on it goes first in that group.
    private func caption(_ title: String, note: String, shown: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            SettingsCaption(title).fixedSize()
            Spacer(minLength: 0)
            Text(note).font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(minHeight: 20)
        .dragReorderGroup(shown, dragging: $dragging, over: $overGroup) { place($0, before: nil, shown: shown) }
    }

    /// The first limit on the card, as the page's quick card shows it; what is missing otherwise.
    private var aiValue: String {
        guard let ai, hasAI else { return "No accounts" }
        guard let first = AICardModel(ai: ai, settings: settings.aiUsage).entries.first else { return "No limits" }
        return AIMenuBarItem.valueText(first.line, settings.aiUsage.display)
    }

    private func tile(_ part: OverviewPart) -> some View {
        let glance = AtAGlance.tile(part, snapshot, settings)
        let hidden = settings.isHidden(part)
        // The last visible tile can't be hidden: an empty overview would only show the footer.
        let locked = isLocked(part)
        let title = glance?.title ?? part.pageTitle
        let ringed = selected == part || (dragging != nil && dragging != part && over == part)
        let peers = group(shown: !hidden)
        return EditTile(
            title: title, value: glance?.value ?? aiValue, valueColor: glance?.valueColor ?? .primary, sub: OverviewEdit.hint(part, settings: settings),
            icon: glance?.icon ?? .ai, fill: glance?.fill ?? Theme.Palette.ai.light, dimmed: hidden, grip: true
        ) {
            SettingsSwitch(title: "Show \(title) in the overview", isOn: Binding(get: { !settings.isHidden(part) }, set: { setHidden(part, !$0) }))
                .disabled(locked)
                .opacity(locked ? 0.45 : 1)
                .help(locked ? "At least one tile stays in the overview" : "")
        } foot: {
            Button {
                options(part)
            } label: {
                Text("Settings ›").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.navyText).contentShape(Rectangle())
            }
            .buttonStyle(.plain).fixedSize()
            .accessibilityLabel("\(title) settings")
        }
        .overlay { if ringed { RoundedRectangle(cornerRadius: Paper.radius).strokeBorder(Theme.navyText, lineWidth: 2) } }
        .onTapGesture { selected = part }
        .help("Drag to reorder, or click it and press ⌥⌘↑ or ⌥⌘↓")
        .dragReorder(part, payload: part.rawValue, dragging: $dragging, over: $over, line: false) { from, to in
            if settings.isHidden(from) == settings.isHidden(to) {
                settings.setOverviewOrder(OverviewArrange.move(settings.overviewOrder, from, onto: to)); selected = from
            } else {
                place(from, before: to, shown: !settings.isHidden(to))
            }
        }
        .contextMenu {
            Button("Move Earlier") { step(part, by: -1) }.disabled(peers.first == part)
            Button("Move Later") { step(part, by: 1) }.disabled(peers.last == part)
            Button(hidden ? "Show in the Overview" : "Hide from the Overview") { setHidden(part, !hidden) }.disabled(locked)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(hidden ? "\(title), hidden" : "\(title), \((peers.firstIndex(of: part) ?? 0) + 1) of \(peers.count)")
        .accessibilityAddTraits(selected == part ? .isSelected : [])
        .accessibilityAction(named: "Move earlier") { step(part, by: -1) }
        .accessibilityAction(named: "Move later") { step(part, by: 1) }
    }

    /// Fans: not a section of the popover, so it has no place or switch of its own.
    private func fansTile(_ fans: AtAGlance.Tile) -> some View {
        EditTile(
            title: fans.title, value: fans.value, valueColor: fans.valueColor, sub: "Always last, this page only", icon: fans.icon, fill: fans.fill, dimmed: false,
            grip: false
        ) {
            EmptyView()
        } foot: {
            EmptyView()
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Changes

    private func isLocked(_ part: OverviewPart) -> Bool {
        OverviewEdit.isLocked(part, order: settings.overviewOrder, hidden: settings.hiddenSections, snapshot: snapshot, ai: hasAI)
    }

    private func setHidden(_ part: OverviewPart, _ hidden: Bool) {
        guard !hidden || !isLocked(part) else { return }
        settings.setHidden(part, hidden); selected = part
    }

    /// Dropped in the other group, or on a group's caption: there, before `target` (nil: first).
    private func place(_ part: OverviewPart, before target: OverviewPart?, shown: Bool) {
        guard shown || settings.isHidden(part) || !isLocked(part) else { return }
        settings.placeSection(part, before: target, shown: shown); selected = part
    }

    private func step(_ part: OverviewPart, by offset: Int) {
        settings.setOverviewOrder(OverviewEdit.step(settings.overviewOrder, part, by: offset, among: group(shown: !settings.isHidden(part))))
    }

    /// ⌥⌘↑ and ⌥⌘↓ move the selected tile: the keyboard's way to reorder.
    private var reorderShortcuts: some View {
        ZStack {
            Button("Move the tile earlier") { if let selected { step(selected, by: -1) } }.keyboardShortcut(.upArrow, modifiers: [.command, .option])
            Button("Move the tile later") { if let selected { step(selected, by: 1) } }.keyboardShortcut(.downArrow, modifiers: [.command, .option])
        }
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A tile while the overview is edited: grip, icon, name and switch, its number, what it shows.
private struct EditTile<Control: View, Foot: View>: View {
    var title: String
    var value: String
    var valueColor: Color
    var sub: String
    var icon: HeronIcon
    var fill: UInt32
    var dimmed: Bool
    var grip: Bool
    @ViewBuilder var control: Control
    @ViewBuilder var foot: Foot

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                GripDots().opacity(grip ? 1 : 0)
                HeronIconView(icon, size: 14).foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(Color(nsColor: NSColor(hex: fill)), in: RoundedRectangle(cornerRadius: 5))
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                control
            }
            .frame(minHeight: 24)
            Text(value).font(Theme.display(20)).foregroundStyle(valueColor).lineLimit(1).minimumScaleFactor(0.6).opacity(dimmed ? 0.45 : 1)
            Spacer(minLength: 0)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(sub).font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
                Spacer(minLength: 0)
                foot
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 108, maxHeight: 108, alignment: .topLeading)
        .paperSheet(Theme.sheet)
        .contentShape(Rectangle())
    }
}
