import AppKit
import HeronCore
import SwiftUI

/// Settings › Menu Bar with AI usage selected: what the item shows (the most urgent limits or the
/// ones you choose), the limits in the menu bar as a checklist grouped by account, how many "most
/// urgent" shows, Always show, providers as logo or name, and the limit's name.
/// Everything is stored in `AppSettings.aiUsage`.
struct AIMenuBarOptions: View {
    var dark: Bool
    var shown: Bool
    @Environment(AppSettings.self) private var settings
    /// Optional: without the service (no accounts yet) the lists are empty, never invented.
    @Environment(AIUsageService.self) private var ai: AIUsageService?

    var body: some View {
        @Bindable var settings = settings
        VStack(alignment: .leading, spacing: 0) {
            row("Shows", settings.aiUsage.menuMode == .mostUrgent ? "The limits running out first" : "Exactly the limits ticked below", stacked: true) {
                CompactSegments(
                    title: "Which AI limits show in the menu bar", selection: $settings.aiUsage.menuMode,
                    options: [(.mostUrgent, "Most urgent"), (.chosen, "Chosen")], size: 12)
            }
            if !shown {
                Text("Hidden from the menu bar. Turn it on in the list to show it.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted).padding(.top, 6)
            }
            checklist.padding(.top, 10)
            options.padding(.top, 6)
        }
    }

    // MARK: Limits in the menu bar

    /// Every limit with a percentage, as the menu bar can show it.
    private var lines: [AILimitLine] { ai?.lines.filter { $0.percentLeft != nil } ?? [] }

    /// The limits as the menu bar draws them in this strip's ink; nil when there is nothing to draw.
    @MainActor
    static func image(
        _ item: AIMenuBarItem, dark: Bool, metric: Bool = false, labelsAbove: Bool = false, scale: CGFloat = NSScreen.main?.backingScaleFactor ?? 2
    ) -> NSImage? {
        guard !item.isEmpty else { return nil }
        return MenuBarRenderer.image(
            AIMenuBarView(item: item, ink: MenuBarPane.ink(dark), dark: dark, metric: metric, labelsAbove: labelsAbove).frame(height: 18).fixedSize(), scale: scale)
    }

    /// The chosen limits first, in their order, then the others in account order.
    static func listOrder(_ lines: [AILimitLine], chosen: [String]) -> [AILimitLine] {
        chosen.compactMap { id in lines.first { $0.id == id } } + lines.filter { !chosen.contains($0.id) }
    }

    /// The limits grouped by account, in account order (the checklist's groups).
    static func groups(_ lines: [AILimitLine]) -> [(account: AIAccount, lines: [AILimitLine])] {
        var result: [(account: AIAccount, lines: [AILimitLine])] = []
        for line in lines {
            if let i = result.firstIndex(where: { $0.account.id == line.account.id }) { result[i].lines.append(line) } else { result.append((line.account, [line])) }
        }
        return result
    }

    @ViewBuilder
    private var checklist: some View {
        let chosen = settings.aiUsage.menuChosen
        let groups = Self.groups(lines)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                SettingsCaption("Limits in the menu bar")
                Spacer(minLength: 8)
                if !lines.isEmpty {
                    Text("\(lines.filter { chosen.contains($0.id) }.count) of \(lines.count) shown").font(.system(size: 12)).foregroundStyle(Theme.muted)
                }
            }
            if groups.isEmpty {
                Text("Add an account in AI usage to choose its limits.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(groups.enumerated()), id: \.element.account.id) { i, group in
                        if i > 0 { DashedRule() }
                        groupView(group.account, group.lines)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 2)
                .background(PaperWell(radius: Paper.radius))
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Limits in the menu bar")
                .opacity(settings.aiUsage.menuMode == .chosen ? 1 : 0.45)
                .disabled(settings.aiUsage.menuMode != .chosen)
                .help(settings.aiUsage.menuMode == .chosen ? "" : "Shows: Chosen picks the limits ticked here")
            }
        }
    }

    private func groupView(_ account: AIAccount, _ lines: [AILimitLine]) -> some View {
        let initials = ai?.initials(account)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                ProviderMarkView(account.provider, size: 14)
                Text(account.provider.name + (initials.map { " \($0)" } ?? "")).font(.system(size: 13, weight: .bold)).lineLimit(1)
                Text(account.label).font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .padding(.top, 8).padding(.bottom, 2)
            ForEach(lines) { checkRow($0, account: account, initials: initials) }
        }
        .padding(.bottom, 4)
    }

    private func checkRow(_ line: AILimitLine, account: AIAccount, initials: String?) -> some View {
        let id = line.id
        let on = settings.aiUsage.menuChosen.contains(id)
        let name = "\(account.provider.name)\(initials.map { " \($0)" } ?? "") \(line.metric.title)"
        return Button {
            setChosen(id, !on)
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 3).fill(on ? Theme.navy : Theme.sheet)
                    if !on { RoundedRectangle(cornerRadius: 3).strokeBorder(Theme.muted, lineWidth: 1.5) }
                    if on { Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(.white) }
                }
                .frame(width: 16, height: 16)
                Text(line.metric.title).font(.system(size: 13)).lineLimit(1)
                Spacer(minLength: 8)
                Text(AIMenuBarItem.valueText(line, settings.aiUsage.display)).font(.system(size: 12)).foregroundStyle(Theme.muted).monospacedDigit().lineLimit(1)
            }
            .padding(.leading, 22).padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Show \(name) in the menu bar")
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(on ? "On" : "Off")
    }

    /// Ticking adds the limit at the end of the chosen order; unticking removes it.
    private func setChosen(_ id: String, _ on: Bool) {
        if on { if !settings.aiUsage.menuChosen.contains(id) { settings.aiUsage.menuChosen.append(id) } } else { settings.aiUsage.menuChosen.removeAll { $0 == id } }
    }

    // MARK: The other options

    private var options: some View {
        @Bindable var settings = settings
        let display = settings.aiUsage.display
        let value = lines.first.map { AIMenuBarItem.menuText($0, display) } ?? (display == .left ? "49%" : "51%")
        let tag = lines.first?.metric.title.uppercased() ?? "WEEKLY"
        let urgent = settings.aiUsage.menuMode == .mostUrgent
        return VStack(spacing: 0) {
            greyed(urgent, why: "For Most urgent only") {
                row("How many", "For Most urgent; more show as “+N”", stacked: true) {
                    CompactSegments(
                        title: "How many limits Most urgent shows", selection: $settings.aiUsage.menuCount,
                        options: [(0, "Icon only")] + (1...5).map { ($0, "\($0)") })
                }
            }
            greyed(urgent, why: "For Most urgent only") {
                row("Always show", "Pinned, running out, use it or lose it, then used up") {
                    SettingsSwitch(title: "Always show limits, not only those running out", isOn: $settings.aiUsage.alwaysShow)
                }
            }
            row("Providers as", "Each limit starts with its provider’s logo, or its name", stacked: true) {
                CompactSegments(title: "Providers as", selection: $settings.aiUsage.providersAs, options: [(.logo, "Logo"), (.name, "Name")], size: 12)
            }
            row("Show the limit’s name", "“\(tag) \(value)” or just “\(value)”; Labels sets beside or above") {
                SettingsSwitch(title: "Show the limit’s name", isOn: $settings.aiUsage.showLimitName)
            }
        }
    }

    /// An option this mode can't use: faded, not clickable, its reason as the tooltip.
    private func greyed<Content: View>(_ ok: Bool, why: String, @ViewBuilder content: () -> Content) -> some View {
        content().opacity(ok ? 1 : 0.45).disabled(!ok).help(ok ? "" : why)
    }

    /// `stacked`: a segmented control under its words, as on the Menu bar page's own options.
    private func row<Control: View>(_ title: String, _ hint: String?, stacked: Bool = false, @ViewBuilder control: () -> Control) -> some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .semibold)).fixedSize()
                if let hint {
                    Text(hint).font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control()
        }
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .overlay(alignment: .bottom) { DashedRule() }
    }
}
