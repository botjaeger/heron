import HeronCore
import SwiftUI

/// AI Accounts › Dropdown Card: what the dropdown's AI card shows (the pinned limits, or the limits
/// ticked and dragged into order here, all shown), how many rows, and the summary pill. How usage
/// shows (left or used, resets, pace marks, logo or name) is over it, in Limits.
struct AICardOptions: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AIUsageService.self) private var ai: AIUsageService?
    @State private var dragging: String?
    @State private var over: String?

    /// The names of these options, so searching for one finds the page.
    nonisolated static let searchTerms = ["Dropdown card", "Card shows", "Pinned limits", "Chosen limits", "Rows", "Summary pill"]

    var body: some View {
        @Bindable var settings = settings
        PageGroup("Dropdown Card") {
            SettingsRow(title: "Card shows", first: true) {
                PaperPopUp(title: "Card shows", selection: $settings.aiUsage.cardShows, options: [(.chosen, "Chosen Limits"), (.pinned, "Pinned Limits")])
            }
            // Chosen shows every ticked limit, so Rows is only for Pinned.
            if settings.aiUsage.cardShows == .chosen {
                chosenList.padding(.horizontal, 14).padding(.top, 2).padding(.bottom, 12)
            } else {
                SettingsRow(title: "Rows") {
                    PaperPopUp(title: "Rows on the card", selection: $settings.aiUsage.cardRows, options: (1...5).map { ($0, "\($0)") })
                }
            }
            SettingsRow(title: "Summary pill", subtitle: pillHint) {
                SettingsSwitch(title: "Summary pill", isOn: $settings.aiUsage.cardPill)
            }
        }
    }

    /// The pill as the card draws it now, else what it would say.
    private var pillHint: String {
        guard let pill = ai.flatMap({ AICardModel(ai: $0, settings: settings.aiUsage).pill }) else { return "Such as “2 running out · 1 used up”" }
        return "“\(pill.text)”"
    }

    // MARK: Chosen limits

    /// The limits on the card in their order, then the others: tick to add one, drag to reorder.
    @ViewBuilder private var chosenList: some View {
        let lines = (ai?.lines ?? []).filter { $0.limit != nil && !$0.account.hidden.contains($0.metric.key) }
        let rows = AIMenuBarLimits.listOrder(lines, chosen: settings.aiUsage.cardChosen)
        let shown = rows.filter { settings.aiUsage.cardChosen.contains($0.id) }, others = rows.filter { !settings.aiUsage.cardChosen.contains($0.id) }
        if rows.isEmpty {
            Text(ai?.accounts.isEmpty ?? true ? "Add an account to choose its limits." : "No account has reported yet.")
                .font(.system(size: 12)).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .leading)
        } else {
            // Many accounts make a long list: it scrolls, so the pill and the card stay in the window.
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    caption("Shown", shown.count)
                    ForEach(shown, id: \.id) { row($0, on: true) }
                    if !others.isEmpty {
                        DashedRule().padding(.top, 4)
                        caption("Not shown", others.count)
                        ForEach(others, id: \.id) { row($0, on: false) }
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 250)
            .fixedSize(horizontal: false, vertical: true)
            .background(PaperWell(radius: Paper.radius))
            .dragReorderList(dragging: $dragging, over: $over)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Limits on the card")
        }
    }

    private func caption(_ title: String, _ count: Int) -> some View {
        HStack {
            Text(title).font(.system(size: 12, weight: .bold))
            Spacer(minLength: 8)
            Text("\(count)").font(.system(size: 12)).foregroundStyle(Theme.muted).monospacedDigit()
        }
        .padding(.top, 5).padding(.bottom, 2)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// One limit. Only the ones on the card have an order: the others have no grip and do not drag.
    @ViewBuilder private func row(_ line: AILimitLine, on: Bool) -> some View {
        let id = line.id
        if on {
            checkRow(line, on: true)
                .dragReorder(id, payload: id, dragging: $dragging, over: $over) { from, to in
                    settings.aiUsage.cardChosen = OverviewArrange.move(settings.aiUsage.cardChosen, from, onto: to)
                }
                .contextMenu {
                    Button("Move Up") { step(id, by: -1) }.disabled(settings.aiUsage.cardChosen.first == id)
                    Button("Move Down") { step(id, by: 1) }.disabled(settings.aiUsage.cardChosen.last == id)
                }
                .accessibilityAction(named: "Move up") { step(id, by: -1) }
                .accessibilityAction(named: "Move down") { step(id, by: 1) }
                .help("\(line.account.label): drag to reorder")
        } else {
            checkRow(line, on: false).help(line.account.label)
        }
    }

    private func checkRow(_ line: AILimitLine, on: Bool) -> some View {
        let initials = ai?.initials(line.account)
        let name = "\(line.account.provider.name)\(initials.map { " \($0)" } ?? "") \(line.metric.title)"
        return HStack(spacing: 8) {
            GripDots().opacity(on ? 1 : 0)
            Button {
                settings.aiUsage.cardChosen = Self.chosen(settings.aiUsage.cardChosen, line.id, !on)
            } label: {
                HStack(spacing: 8) {
                    CheckBoxMark(on: on)
                    AIProviderBadge(provider: line.account.provider, initials: initials, size: 13).padding(.trailing, initials == nil ? 0 : 4)
                    Text(line.metric.title).font(.system(size: 13, weight: .medium)).lineLimit(1).layoutPriority(1)
                    Text(line.account.label).font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 4)
                    Text(AIMenuBarItem.valueText(line, settings.aiUsage.display)).font(.system(size: 12)).foregroundStyle(Theme.muted).monospacedDigit()
                        .fixedSize()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Show \(name), \(line.account.label), on the card")
            .accessibilityAddTraits(.isToggle)
            .accessibilityValue(on ? "On" : "Off")
        }
        .frame(minHeight: 26)
    }

    /// Ticking adds the limit at the end of the card's order; unticking removes it.
    static func chosen(_ list: [String], _ id: String, _ on: Bool) -> [String] {
        on ? (list.contains(id) ? list : list + [id]) : list.filter { $0 != id }
    }

    private func step(_ id: String, by offset: Int) {
        settings.aiUsage.cardChosen = OverviewArrange.step(settings.aiUsage.cardChosen, id, by: offset)
    }
}
