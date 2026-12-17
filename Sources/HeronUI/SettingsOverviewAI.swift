import HeronCore
import SwiftUI

/// Settings › Overview with AI usage selected: what the card shows (most urgent, pinned, or the
/// limits ticked and dragged into order here, all shown), how many rows, and the summary pill. Display
/// options (left or used, reset format, pace marks, logo or name) live in Settings › AI Usage.
struct AIOverviewControls: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AIUsageService.self) private var ai: AIUsageService?
    @Environment(\.settingsNavigate) private var navigate
    @State private var dragging: String?
    @State private var over: String?

    /// The section row's second line: "Most urgent · 3 rows", "Chosen · 4 limits".
    static func hint(_ o: AIUsageSettings) -> String {
        if o.cardShows == .chosen { return "Chosen · \(o.cardChosen.count) limit\(o.cardChosen.count == 1 ? "" : "s")" }
        let source: String
        switch o.cardShows {
        case .mostUrgent: source = "Most urgent"
        case .pinned: source = "Pinned"
        case .chosen: source = "Chosen"
        }
        return "\(source) · \(o.cardRows) row\(o.cardRows == 1 ? "" : "s")"
    }

    var body: some View {
        @Bindable var settings = settings
        VStack(alignment: .leading, spacing: 0) {
            OptionRow(title: "Card shows", hint: "Your chosen limits, or the pinned ones first", first: true) {
                CompactSegments(
                    title: "Card shows", selection: $settings.aiUsage.cardShows,
                    options: [(.mostUrgent, "Most urgent"), (.pinned, "Pinned"), (.chosen, "Chosen")], size: 12)
            }
            if settings.aiUsage.cardShows == .chosen {
                chosenList.padding(.top, 8)
            }
            // Chosen shows every ticked limit, so Rows is only for Most urgent and Pinned.
            if settings.aiUsage.cardShows != .chosen {
                OptionRow(title: "Rows", hint: "How many limits the card lists") {
                    CompactSegments(title: "Rows on the card", selection: $settings.aiUsage.cardRows, options: (1...5).map { ($0, "\($0)") }, size: 12)
                }
            }
            OptionRow(title: "Summary pill", hint: "“2 running out · 1 used up”") {
                SettingsSwitch(title: "Summary pill", isOn: $settings.aiUsage.cardPill)
            }
            Text("Left or used, reset format, pace marks and logo or name apply everywhere.")
                .font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
            SettingsLink(title: "They are in AI Usage ›") { navigate?(.aiUsage) }
                .font(.system(size: 12))
                .padding(.top, 4)
        }
    }

    // MARK: Chosen limits

    /// Every limit, the ticked ones first in their order: tick to add one, drag to reorder.
    @ViewBuilder private var chosenList: some View {
        let lines = (ai?.lines ?? []).filter { $0.limit != nil && !$0.account.hidden.contains($0.metric.key) }
        let rows = AIMenuBarOptions.listOrder(lines, chosen: settings.aiUsage.cardChosen)
        if rows.isEmpty {
            Text("Add an account in Settings › AI Usage to choose its limits.")
                .font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        } else {
            // Many accounts make a long list: it scrolls, so Rows and the pill stay in the window.
            OptionCard {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { i, line in chosenRow(line, first: i == 0) }
                    }
                }
                .frame(maxHeight: 210)
            }
            .dragReorderList(dragging: $dragging, over: $over)
        }
    }

    private func chosenRow(_ line: AILimitLine, first: Bool) -> some View {
        let id = line.id
        let on = settings.aiUsage.cardChosen.contains(id)
        let initials = ai?.initials(line.account)
        let name = "\(line.account.provider.name)\(initials.map { " \($0)" } ?? "") \(line.metric.title)"
        return HStack(spacing: 8) {
            GripDots().opacity(on ? 1 : 0.4)
            AIProviderBadge(provider: line.account.provider, initials: initials, size: 13).padding(.trailing, initials == nil ? 0 : 4)
            Text(line.metric.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 0)
            SettingsSwitch(title: "Show \(name) on the card", isOn: Binding(get: { on }, set: { setChosen(id, $0) }))
        }
        .padding(.horizontal, 6).padding(.vertical, 5)
        .frame(minHeight: 34)
        .overlay(alignment: .top) { if !first { DashedRule() } }
        .help(on ? "\(line.account.label): drag to reorder" : "\(line.account.label): switch on to show it on the card")
        // Only the chosen limits have an order: a drop involving an unchosen one does nothing.
        .dragReorder(id, payload: id, dragging: $dragging, over: $over) { from, to in
            let chosen = settings.aiUsage.cardChosen
            guard chosen.contains(from), chosen.contains(to) else { return }
            settings.aiUsage.cardChosen = OverviewArrange.move(chosen, from, onto: to)
        }
        .contextMenu {
            Button("Move Up") { step(id, by: -1) }.disabled(!on || settings.aiUsage.cardChosen.first == id)
            Button("Move Down") { step(id, by: 1) }.disabled(!on || settings.aiUsage.cardChosen.last == id)
        }
        .accessibilityAction(named: "Move up") { step(id, by: -1) }
        .accessibilityAction(named: "Move down") { step(id, by: 1) }
    }

    /// Ticking adds the limit at the end of the card's order; unticking removes it.
    private func setChosen(_ id: String, _ on: Bool) {
        settings.aiUsage.cardChosen = Self.chosen(settings.aiUsage.cardChosen, id, on)
    }

    static func chosen(_ list: [String], _ id: String, _ on: Bool) -> [String] {
        on ? (list.contains(id) ? list : list + [id]) : list.filter { $0 != id }
    }

    private func step(_ id: String, by offset: Int) {
        settings.aiUsage.cardChosen = OverviewArrange.step(settings.aiUsage.cardChosen, id, by: offset)
    }
}
