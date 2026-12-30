import HeronCore
import SwiftUI

// The Overview page's Edit (Apple HIG boards): the page's own tiles, each with a checkbox, dragged
// into order. The dropdown's cards follow the same order; they are hidden in Settings › Menu Bar.

/// The rules behind Edit, pure (the tests check them).
@MainActor enum OverviewEdit {
    /// Whether the checkbox may not hide `part`: it is the last tile the overview draws (Battery on a
    /// Mac without one, and AI Usage without an account, are not drawn, so they never count).
    static func isLocked(_ part: OverviewPart, order: [OverviewPart], hidden: Set<OverviewPart>, snapshot: Snapshot, ai: Bool) -> Bool {
        guard !hidden.contains(part) else { return false }
        return OverviewSection.parts(order: order, hidden: hidden, snapshot: snapshot, ai: ai) == [part]
            || order.filter { !hidden.contains($0) }.count == 1
    }

    /// The order with `tile` one place earlier or later among the tiles drawn; ones this Mac does
    /// not draw are stepped over.
    static func step(_ order: [OverviewTile], _ tile: OverviewTile, by offset: Int, among drawn: [OverviewTile]) -> [OverviewTile] {
        guard let i = drawn.firstIndex(of: tile), drawn.indices.contains(i + offset) else { return order }
        return OverviewArrange.move(order, tile, onto: drawn[i + offset])
    }
}

/// The page's content while it is edited.
struct OverviewEditor: View {
    var snapshot: Snapshot
    /// The page's content width.
    var width: CGFloat
    @Environment(AppSettings.self) private var settings
    @Environment(AIUsageService.self) private var ai: AIUsageService?
    @State private var dragging: OverviewTile?
    /// The tile the dragged one would land on: it is ringed.
    @State private var over: OverviewTile?
    /// The tile ⌥⌘↑ and ⌥⌘↓ move: the last one clicked or dropped; none at first.
    @State private var selected: OverviewTile?

    /// Every tile this Mac draws, hidden ones too.
    private var tiles: [GlanceTile] { settings.tileOrder.compactMap { OverviewTiles.tile($0, snapshot, settings, ai) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("Select the tiles to show. Drag a tile to change the order here and in the menu bar dropdown.")
                    .font(.system(size: 13)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                SettingsLink(title: "Restore Defaults") { settings.restoreOverviewDefaults() }
                    .help("Shows every tile, in the order Heron ships them")
            }
            .padding(.horizontal, 1)
            TileGrid(width: width) { ForEach(tiles) { cell($0) } }
                // A drag let go outside the tiles never drops: the next move over them clears its fade.
                .dragReorderList(dragging: $dragging, over: $over)
        }
        .opacity(snapshot.awaitingReadings ? 0 : 1)
        .background { reorderShortcuts }
    }

    private func cell(_ tile: GlanceTile) -> some View {
        let id = tile.id
        let hidden = settings.isTileHidden(id)
        // The last visible tile can't be hidden: an empty overview would show nothing.
        let locked = isLocked(id)
        let drawn = tiles.map(\.id)
        let ringed = selected == id || (dragging != nil && dragging != id && over == id)
        return TileCard(tile: tile)
            .opacity(hidden ? 0.5 : 1)
            .overlay(alignment: .topTrailing) {
                PaperCheckbox(title: "Show \(tile.title) in the overview", isOn: Binding(get: { !settings.isTileHidden(id) }, set: { setHidden(id, !$0) }))
                    .disabled(locked)
                    .help(locked ? "One tile stays in the overview" : "")
                    .padding(.top, 17).padding(.trailing, 14)
            }
            .overlay { if ringed { RoundedRectangle(cornerRadius: PageMetrics.cardRadius).strokeBorder(Theme.navyText, lineWidth: 2) } }
            .onTapGesture { selected = id }
            .help("Drag to change the order, or click it and press ⌥⌘↑ or ⌥⌘↓")
            .dragReorder(id, payload: id.id, dragging: $dragging, over: $over, line: false) { from, to in
                settings.setTileOrder(OverviewArrange.move(settings.tileOrder, from, onto: to)); selected = from
            }
            .contextMenu {
                Button("Move Earlier") { step(id, by: -1) }.disabled(drawn.first == id)
                Button("Move Later") { step(id, by: 1) }.disabled(drawn.last == id)
                Button(hidden ? "Show in the Overview" : "Hide from the Overview") { setHidden(id, !hidden) }.disabled(locked)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(hidden ? "\(tile.title), hidden" : "\(tile.title), \((drawn.firstIndex(of: id) ?? 0) + 1) of \(drawn.count)")
            .accessibilityAddTraits(selected == id ? .isSelected : [])
            .accessibilityAction(named: "Move earlier") { step(id, by: -1) }
            .accessibilityAction(named: "Move later") { step(id, by: 1) }
    }

    // MARK: Changes

    private func isLocked(_ tile: OverviewTile) -> Bool {
        guard let part = tile.part else { return false }
        return OverviewEdit.isLocked(
            part, order: settings.overviewOrder, hidden: settings.hiddenTiles, snapshot: snapshot, ai: !(ai?.accounts.isEmpty ?? true))
    }

    private func setHidden(_ tile: OverviewTile, _ hidden: Bool) {
        guard !hidden || !isLocked(tile) else { return }
        if let part = tile.part { settings.setTileHidden(part, hidden) } else { settings.fansTileHidden = hidden }
    }

    private func step(_ tile: OverviewTile, by offset: Int) {
        settings.setTileOrder(OverviewEdit.step(settings.tileOrder, tile, by: offset, among: tiles.map(\.id)))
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
