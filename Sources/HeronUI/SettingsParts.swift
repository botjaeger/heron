import AppKit
import HeronCore
import SwiftUI

// The Settings window's building blocks, from the Settings design canvas: the sidebar with its
// search, the pane header, captioned cards of rows, the notification banner.

// MARK: - Panes: look, search and the settings each one holds

extension SettingsPane {
    /// The pane's glyph: the same icons as the popover.
    var icon: HeronIcon {
        switch self {
        case .general: return .general
        case .menuBar: return .menuBar
        case .aiUsage: return .ai
        case .alerts: return .alerts
        case .updates: return .updates
        }
    }

    /// The panes the sidebar lists. About is the About window, opened from the sidebar's footer.
    public static let sidebar: [SettingsPane] = [.general, .menuBar, .aiUsage, .alerts, .updates]

    /// The names of the options the pane shows, so searching for one finds its pane.
    public var searchTerms: [String] {
        switch self {
        case .general:
            return [
                "Open at login", "Launch at login", "Notifications", "Appearance", "Light", "Dark", "Temperature", "Celsius", "Fahrenheit", "°C", "°F",
                "Graphs show the last", "Graph history", "History", "Clear history", "Slow down on low battery", "Reset all settings", "What’s New", "What's New",
                "Privacy Mode", "Screen sharing", "Screen recording", "Look", "About Heron",
            ]
        case .menuBar:
            return [
                "Heron icon", "Colour", "Monochrome", "Metric", "Spacing", "Compact", "Wide", "Red warnings", "Labels", "Beside", "Above",
                "Items", "Shows as", "Order", "Label above the bar", "Show the label", "Show which sensor", "Hottest",
                "Units", "Bytes", "Bits",
                "AI usage", "Limits in the menu bar", "Chosen limits", "Providers as", "Limit’s name", "Limit's name",
                "All items", "In the menu bar", "Hidden",
            ]
        case .aiUsage:
            return [
                "Accounts", "Add account", "Sign in", "Browser sign-in", "Device code", "Claude", "ChatGPT", "Codex", "OpenCode", "Claude Code", "Antigravity", "Gemini",
                "Show usage as", "Left", "Used", "Reset times", "Pace marks", "Providers as", "Logo", "Name",
                "Thresholds", "Warning", "Critical", "Remove account", "Usage", "Limit resets",
                "Global shortcut", "Command line",
            ] + AICardOptions.searchTerms
        case .alerts:
            return [
                "Rules", "Notifications", "Add rule", "Edit rule", "Limit repeats", "Repeat", "Battery low", "Battery health",
                "Play a sound", "Open System Settings", "Recent", "Sent", "AI limits", "Burning fast", "Use it or lose it",
            ]
        case .updates:
            return [
                "Check automatically", "Check for updates automatically", "Install automatically", "Install updates automatically", "Channel", "Stable", "Beta",
                "Check Now", "What’s New", "What's New", "Version",
            ]
        }
    }

    /// The AppSettings keys the pane has a control for. Every user-facing key is in exactly one
    /// list or more (a guard test checks this against `AppSettings.keys`).
    public var keys: [String] {
        switch self {
        case .general: return ["appearance", "temperatureUnit", "graphRange", "slowOnLowBattery"]
        case .menuBar: return ["menuItems", "showIcon", "colourMode", "spacing", "warnRed", "menuLabelPlacement", "networkInBits", "aiUsage"]
        case .aiUsage: return ["aiUsage"]
        case .alerts: return ["alertRules", "alertCooldown", "recentAlerts", "aiUsage"]
        case .updates: return ["betaUpdates"]
        }
    }

    /// Stored keys with no control: first-run and changelog state, which Heron keeps for itself.
    public static let internalKeys = ["onboardingDone", "lastSeenVersion"]

    /// The panes the sidebar lists for a search: every pane for an empty query, otherwise those
    /// whose title or one of whose options contains the query (ignoring case), in pane order.
    public static func matching(_ query: String) -> [SettingsPane] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return sidebar }
        return allCases.filter { pane in
            ([pane.title] + pane.searchTerms).contains { $0.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }
}

extension HeronPage {
    /// A page a search lists; `options`: what matched is among its options, so it opens with them.
    struct Match: Hashable {
        var page: HeronPage
        var options = false
    }

    /// What the Overview page has outside its Edit ("Update every" lives there only).
    static let overviewSearchTerms = ["Update every", "Interval", "Refresh rate", "How often"]
    /// What its Edit has.
    static let overviewEditTerms = ["Edit overview", "At a glance", "Tiles", "Popover", "Order", "Hide", "Show", "Hidden", "Restore defaults", "Reorder"]

    /// What only a hardware page's Settings side has, by the names shown there and the ones they had.
    static func optionTerms(_ part: OverviewPart) -> [String] {
        switch part {
        case .cpu: return ["Each core", "Show logical cores", "Show top processes"]
        case .memory: return ["Largest apps", "Show top processes"]
        case .network: return ["Units", "Bytes", "Bits", "Public address", "Public IP look-up"]
        case .disk: return ["Hide disk images"]
        case .sensors: return ["Dropdown card", "Temperatures", "Fan speed", "Fans", "Name the hottest", "Hide unnamed"]
        case .gpu, .battery, .ai: return []
        }
    }

    /// The AppSettings keys the Overview page has a control for: "Update every", and its Edit's
    /// order and hidden tiles.
    public static let overviewKeys = ["interval", "overviewOrder", "hiddenSections"]

    /// The keys the Overview page and the hardware pages' Settings sides have a control for; with the
    /// panes' keys and the internal ones, every stored key (guard: `everySettingBelongsToAPane`).
    public static var pageKeys: [String] { overviewKeys + hardware.flatMap(optionKeys) }

    /// The pages (not panes) a search lists: Overview and the hardware pages (`hardware`: the ones
    /// this Mac has) whose name or one of whose options matches.
    static func pagesMatching(_ query: String, hardware: [OverviewPart] = HeronPage.hardware) -> [Match] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        func has(_ terms: [String]) -> Bool { terms.contains { $0.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil } }
        var found: [Match] = []
        if has(["Overview"] + overviewSearchTerms) { found.append(Match(page: .overview)) } else if has(overviewEditTerms) { found.append(Match(page: .overview, options: true)) }
        for part in hardware {
            let names = [part.pageTitle, part.title] + (part == .battery ? ["Charge limit", "Open Battery Settings"] : [])
            if has(optionTerms(part)) { found.append(Match(page: .section(part), options: true)) } else if has(names) { found.append(Match(page: .section(part))) }
        }
        return found
    }

    /// What a search lists, in the sidebar's order: pages, then panes. AI usage opens on its
    /// Settings side when a card option matched.
    static func matching(_ query: String, hardware: [OverviewPart] = HeronPage.hardware) -> [Match] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        return pagesMatching(q, hardware: hardware)
            + SettingsPane.matching(q).map { pane in
                Match(page: .pane(pane), options: pane == .aiUsage && AICardOptions.searchTerms.contains { $0.localizedCaseInsensitiveContains(q) })
            }
    }
}

/// The overview order as the Overview page's Edit changes it (and the menu bar order Settings › Menu Bar
/// edits): drag one onto another, or step it up and down. Pure, so the tests can check it.
enum OverviewArrange {
    /// `part` takes `target`'s place; the sections in between shift by one. Dragging down past a
    /// section and up past one both work, as the pointer enters each row.
    static func move<Part: Equatable>(_ order: [Part], _ part: Part, onto target: Part) -> [Part] {
        guard part != target, let to = order.firstIndex(of: target), order.contains(part) else { return order }
        var result = order.filter { $0 != part }
        result.insert(part, at: min(to, result.count))
        return result
    }

    /// One place up (-1) or down (+1); at either end nothing changes.
    static func step<Part: Equatable>(_ order: [Part], _ part: Part, by offset: Int) -> [Part] {
        guard let i = order.firstIndex(of: part), order.indices.contains(i + offset) else { return order }
        var result = order
        result.swapAt(i, i + offset)
        return result
    }
}

// MARK: - Navigation

private struct SettingsNavigateKey: EnvironmentKey {
    static var defaultValue: ((SettingsPane) -> Void)? { nil }
}

extension EnvironmentValues {
    /// Switches the Settings window to another pane ("Battery notifications are in Alerts ›"). Nil outside the window.
    var settingsNavigate: ((SettingsPane) -> Void)? {
        get { self[SettingsNavigateKey.self] }
        set { self[SettingsNavigateKey.self] = newValue }
    }
}

// MARK: - Sidebar

/// The Heron window's sidebar (Main mockup): the search field; Overview; Hardware (one row per
/// page this Mac has a reading for); Accounts › AI usage; then, at the foot, Menu bar, Alerts and
/// Settings, "Heron 1.0.0 · About" and the machine card. A search lists the pages and
/// panes it matches instead of the groups.
struct SettingsSidebar: View {
    var selection: HeronPage
    @Binding var query: String
    /// About is open in the page's place: the footer's About link shows it, a row closes it.
    @Binding var about: Bool
    /// Opens a page, with its options when a search matched one of them.
    var open: (HeronPage.Match) -> Void
    @FocusState private var searching: Bool
    @Environment(AppServices.self) private var services
    @Environment(Monitor.self) private var monitor

    static let width: CGFloat = 200

    /// The hardware rows: every page but Battery on a Mac without one (`OverviewSection.parts`).
    static func hardware(_ s: Snapshot) -> [OverviewPart] {
        OverviewSection.parts(order: HeronPage.hardware, hidden: [], snapshot: s)
    }

    var body: some View {
        let searched = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let found = HeronPage.matching(query, hardware: Self.hardware(monitor.snapshot))
        VStack(alignment: .leading, spacing: 0) {
            // Room for the window's traffic lights.
            Color.clear.frame(height: 44)
            searchField.padding(.horizontal, 12)
            Color.clear.frame(height: 10)
            if searched {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(found, id: \.page) { match in
                        row(match.page, title: Self.resultTitle(match.page), icon: Self.icon(match.page), color: Theme.muted, options: match.options)
                    }
                }
                .padding(.horizontal, 8)
                if found.isEmpty {
                    Text("No settings match “\(query.trimmingCharacters(in: .whitespacesAndNewlines))”.")
                        .font(.system(size: 12)).foregroundStyle(Theme.muted)
                        .padding(.horizontal, 16).padding(.vertical, 6)
                }
                Spacer(minLength: 0)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    row(.overview, title: "Overview", icon: .overview, color: Theme.navy)
                    groupLabel("Hardware")
                    ForEach(Self.hardware(monitor.snapshot)) { part in row(.section(part), title: part.pageTitle, icon: part.icon, color: part.color) }
                    groupLabel("Accounts")
                    row(.pane(.aiUsage), title: SettingsPane.aiUsage.pageTitle, icon: .ai, color: Theme.ai)
                    Spacer(minLength: 0)
                    row(.pane(.menuBar), title: SettingsPane.menuBar.pageTitle, icon: .menuBar, color: Theme.navy)
                    row(.pane(.alerts), title: SettingsPane.alerts.pageTitle, icon: .alerts, color: Theme.muted)
                    row(.pane(.general), title: "Settings", icon: .general, color: Theme.muted)
                }
                .padding(.horizontal, 8)
            }
            footer
            MachineCard().padding(.horizontal, 10).padding(.bottom, 10)
        }
        .frame(width: Self.width)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    /// "HARDWARE", "ACCOUNTS": small caps over a group.
    private func groupLabel(_ text: String) -> some View {
        Text(text.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(11 * Paper.labelTracking).foregroundStyle(Theme.muted)
            .padding(.horizontal, 10).padding(.top, 14).padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            HeronIconView(.search, size: 14, weight: 2).foregroundStyle(Theme.muted)
            TextField("Search settings", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($searching)
                .accessibilityLabel("Search settings")
                // Return opens the first page that matches.
                .onSubmit { if let first = HeronPage.matching(query, hardware: Self.hardware(monitor.snapshot)).first { open(first) } }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(PaperWell())
        .overlay(RoundedRectangle(cornerRadius: Paper.wellRadius).strokeBorder(Color.accentColor, lineWidth: searching ? 2 : 0))
    }

    /// A search result's name: a pane by its own ("Updates"), not the Settings page it is on.
    private static func resultTitle(_ page: HeronPage) -> String {
        if case .pane(let pane) = page { return pane.title }
        return page.title
    }

    private static func icon(_ page: HeronPage) -> HeronIcon {
        switch page {
        case .overview: return .overview
        case .section(let part): return part.icon
        case .pane(let pane): return pane.icon
        }
    }

    private func row(_ page: HeronPage, title: String, icon: HeronIcon, color: Color, options: Bool = false) -> some View {
        let on = page.sidebarRow == selection.sidebarRow && !about
        return Button {
            open(HeronPage.Match(page: page, options: options))
        } label: {
            HStack(spacing: 10) {
                HeronIconView(icon, size: 17, weight: 2).foregroundStyle(color).frame(width: 18)
                Text(title).font(.system(size: 13, weight: on ? .semibold : .regular)).foregroundStyle(Color.primary).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            // The chosen page is a sheet lying on the stock.
            .background {
                if on { RoundedRectangle(cornerRadius: Paper.radius).fill(Theme.sheet).paperShadow(lifted: false) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// The version, and About at the other edge: it opens in the page's place, and the link stays highlighted while it is open.
    private var footer: some View {
        HStack(spacing: 6) {
            Text("Heron \(services.appVersion)").monospacedDigit()
            // About on the far side of the sidebar, apart from the version.
            Spacer(minLength: 8)
            if about {
                Text("About").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.primary)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Theme.settingsSelection, in: RoundedRectangle(cornerRadius: 5))
                    .accessibilityLabel("About Heron").accessibilityAddTraits(.isSelected)
            } else {
                SettingsLink(title: "About") { about = true }
                    .accessibilityLabel("About Heron")
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(Theme.muted)
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
    }
}

/// The machine card at the sidebar's foot (Main mockup): the Mac's name, then its macOS version
/// on the left and how long it has been up on the right, white on navy. The name and uptime are
/// the popover header's (`SystemInfo.friendlyName`, `Format.uptime`).
struct MachineCard: View {
    static var macOS: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "macOS \(v.majorVersion).\(v.minorVersion)" + (v.patchVersion > 0 ? ".\(v.patchVersion)" : "")
    }

    var body: some View {
        // The uptime moves on by the minute.
        TimelineView(.periodic(from: .now, by: 60)) { context in
            VStack(alignment: .leading, spacing: 2) {
                // Two lines when the name and chip do not fit one ("MacBook Pro 16″ · M3 Max"):
                // the break goes at the dot, never a dot left hanging at a line's end.
                ViewThatFits(in: .horizontal) {
                    Text(SystemInfo.friendlyName).lineLimit(1)
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(SystemInfo.friendlyName.components(separatedBy: " · "), id: \.self) { Text($0) }
                    }
                }
                .font(.system(size: 13, weight: .semibold))
                HStack(spacing: 8) {
                    Text(Self.macOS)
                    Spacer(minLength: 4)
                    if let boot = SystemInfo.bootDate { Text("up \(Format.uptime(since: boot, now: context.date))").monospacedDigit() }
                }
                .font(.system(size: 12)).opacity(0.85)
            }
            .foregroundStyle(Color.white)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .paperSheet(Theme.navy)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Pane parts

/// A rounded group of rows, a line between each.
struct SettingsCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .frame(maxWidth: .infinity)
            .paperSheet(Theme.settingsCard)
    }
}

/// A title (and a note under it) on the left, a control on the right. Every row but the first
/// in its card draws the line above it.
struct SettingsRow<Control: View>: View {
    var title: String
    var subtitle: String?
    var first = false
    var minHeight: CGFloat = 44
    /// The control on its own line under the text: a wide control next to a long note would
    /// squeeze the note into a narrow column.
    var stacked = false
    /// Extra room on the left for a row that depends on the one above it (Install needs Check).
    var indent: CGFloat = 0
    @ViewBuilder var control: Control

    var body: some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 14))
        layout {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium)).fixedSize()
                if let subtitle {
                    Text(Units.keepTogether(subtitle)).font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            .layoutPriority(1)
            if !stacked { Spacer(minLength: 8) }
            control
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 14 + indent).padding(.trailing, 14).padding(.vertical, 8)
        .frame(minHeight: minHeight)
        .overlay(alignment: .top) { if !first { DashedRule().padding(.horizontal, 14) } }
    }
}

/// A switch whose spoken name is the row's title.
struct SettingsSwitch: View {
    var title: String
    @Binding var isOn: Bool
    var body: some View {
        Toggle(title, isOn: $isOn).toggleStyle(PaperSwitchStyle()).labelsHidden().accessibilityLabel(title)
    }
}

/// A segmented control sized to its segments.
struct SettingsSegments<Value: Hashable>: View {
    var title: String
    @Binding var selection: Value
    var options: [(Value, String)]
    var body: some View {
        CompactSegments(title: title, selection: $selection, options: options, size: 12)
    }
}

/// A segmented control whose segments are as wide as their words (the native one makes every
/// segment as wide as the widest): Settings › Menu Bar's one-row Appearance needs the room.
/// `fill`: the segments share the width they are given.
struct CompactSegments<Value: Hashable>: View {
    var title: String
    @Binding var selection: Value
    var options: [(Value, String)]
    var fill = false
    var size: CGFloat?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                PaperSegment(label: option.1, on: option.0 == selection, size: size ?? (fill ? 12 : 11), fill: fill) { selection = option.0 }
            }
        }
        .padding(3)
        .background(PaperWell())
        .fixedSize(horizontal: !fill, vertical: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

/// "PREVIEW · CPU PANEL": a small caption in capitals.
struct SettingsCaption: View {
    var text: String
    var size: CGFloat = 11
    init(_ text: String, size: CGFloat = 11) { self.text = text; self.size = size }
    var body: some View {
        Text(text.uppercased()).font(.system(size: size, weight: .semibold)).tracking(Paper.labelTracking * size).foregroundStyle(Theme.muted)
    }
}

/// A card of rows under its name in small caps ("DISPLAY"): a group in a Settings pane.
struct SettingsGroup<Content: View>: View {
    var title: String
    var top: CGFloat = 18
    @ViewBuilder var content: Content
    init(_ title: String, top: CGFloat = 18, @ViewBuilder content: () -> Content) {
        self.title = title; self.top = top; self.content = content()
    }
    var body: some View {
        SettingsCard {
            SettingsCaption(title).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 2)
            content
            Color.clear.frame(height: 4)
        }
        .padding(.top, top)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

/// A link in the CPU colour: "Battery notifications are in Alerts ›".
struct SettingsLink: View {
    var title: String
    var action: () -> Void
    var body: some View {
        Button(action: action) { Text(title).foregroundStyle(Theme.cpu).contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isLink)
    }
}

/// A notification as macOS shows it: the Heron icon, a bold title and "now", the text under it.
struct NotificationBanner: View {
    var title: String
    var message: String
    var width: CGFloat? = 340

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            HeronMark(size: 32)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title).font(.system(size: 13, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Text("now").font(.system(size: 11)).foregroundStyle(Theme.muted)
                }
                Text(message).font(.system(size: 12)).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(width: width, alignment: .leading)
        .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
        .background(Theme.settingsSelection, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.settingsLine, lineWidth: 1))
        .compositingGroup()
        .shadow(color: .black.opacity(0.25), radius: 9, y: 4)
        .accessibilityElement(children: .combine)
    }
}

/// Wrapping text never splits a number from its unit ("24 h", "10 GB", "30 s").
enum Units {
    static func keepTogether(_ text: String) -> String {
        text.replacing(/(\d) (h|s|min|ms|GB|MB|KB|TB|GB\/s|MB\/s|KB\/s|rpm|W|%|°C|°F)(?=\W|$)/) { "\($0.output.1)\u{00A0}\($0.output.2)" }
    }
}
