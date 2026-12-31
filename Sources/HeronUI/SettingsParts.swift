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

    /// The panes the sidebar lists, in order.
    public static let sidebar: [SettingsPane] = [.general, .menuBar, .alerts, .aiUsage, .updates]

    /// The names of the options the pane shows, so searching for one finds its pane.
    public var searchTerms: [String] {
        switch self {
        case .general:
            return [
                "Open at login", "Launch at login", "Update every", "Interval", "Refresh rate", "How often", "Notifications", "Appearance", "Light", "Dark", "Temperature",
                "Celsius", "Fahrenheit", "°C", "°F", "Graphs show the last", "Graph history", "History", "Clear history", "Slow down on low battery", "Reset all settings",
                "Privacy Mode", "Screen sharing", "Screen recording", "Look",
            ]
        case .menuBar:
            return [
                "Heron icon", "Color", "Colour", "Monochrome", "Metric colors", "Spacing", "Compact", "Wide", "Red warnings", "Labels", "Beside", "Above",
                "Items", "Style in menu bar", "Order", "Show the label", "Hottest", "Preview",
                "Dropdown", "Dropdown card", "Hidden", "Name the hottest sensor", "Fan speed", "Temperatures on the card",
                "Limits in the menu bar", "Chosen limits", "Limit’s name", "Limit's name",
            ]
        case .aiUsage:
            return [
                "Accounts", "Add account", "Sign in", "Browser sign-in", "Device code", "Claude", "ChatGPT", "Codex", "OpenCode", "Claude Code", "Antigravity", "Gemini",
                "Show usage as", "Amount left", "Amount used", "Reset times", "Pace marks", "Providers", "Logo", "Name",
                "Low at", "Critical at", "Remove account", "Record shortcut", "Global shortcut", "Command line",
            ] + AICardOptions.searchTerms
        case .alerts:
            return [
                "Rules", "Notifications", "Add rule", "Edit rule", "Limit repeats", "Repeat", "Battery low", "Battery health",
                "Play a sound", "Recent", "Sent", "AI limits", "A limit is low", "A limit is critical", "Runs out before it resets",
            ]
        case .updates:
            return [
                "Check for updates", "Install updates", "Get beta versions", "Channel", "Beta", "Check Now", "Release notes", "What’s New", "What's New", "Version",
            ]
        }
    }

    /// The AppSettings keys the pane has a control for. Every user-facing key is in exactly one
    /// list or more (a guard test checks this against `AppSettings.keys`).
    public var keys: [String] {
        switch self {
        case .general: return ["appearance", "temperatureUnit", "interval", "graphRange", "slowOnLowBattery"]
        case .menuBar:
            return [
                "menuItems", "showIcon", "colourMode", "spacing", "warnRed", "menuLabelPlacement", "menuDrives", "aiUsage", "hiddenSections",
                "sensorCard", "sensorCardFans", "nameHottest",
            ]
        case .aiUsage: return ["aiUsage"]
        case .alerts: return ["alertRules", "alertCooldown", "recentAlerts", "aiUsage"]
        case .updates: return ["betaUpdates"]
        }
    }

    /// Stored keys with no control in a pane: first-run and changelog state, which Heron keeps for
    /// itself, and whether the sidebar is hidden (its button and View › Hide Sidebar).
    public static let internalKeys = ["onboardingDone", "lastSeenVersion", "sidebarHidden"]

    /// The panes a search lists: every pane for an empty query, otherwise those whose title or one
    /// of whose options contains the query (ignoring case), in the sidebar's order.
    public static func matching(_ query: String) -> [SettingsPane] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return sidebar }
        return sidebar.filter { pane in
            let term = HeronPage.first(q, in: [pane.title] + pane.searchTerms)
            return term != nil
        }
    }
}

extension HeronPage {
    /// A page a search lists; `options`: what matched is in Overview's Edit, so it opens with it;
    /// `term`: the option that matched, when the page's own name did not.
    struct Match: Hashable {
        var page: HeronPage
        var options = false
        var term: String?
    }

    /// What Overview's Edit has.
    static let overviewEditTerms = ["Edit overview", "Tiles", "Reorder", "Restore defaults"]

    /// What a page has besides its name: its readings and lists, its View Options, the names it had.
    static func terms(_ part: OverviewPart) -> [String] {
        switch part {
        case .cpu: return ["CPU", "Cores", "Performance", "Efficiency", "Load average", "Top processes", "Show cores", "Clock"]
        case .gpu: return ["GPU", "Renderer", "Tiler"]
        case .memory: return ["Pressure", "Swap", "Cached files", "Largest apps", "Top processes"]
        case .disk: return ["Disk", "Drives", "Volumes", "SSD temperature", "Hide disk images"]
        case .network: return ["Download", "Upload", "Units", "Rates in bits", "Bytes", "Public IP address", "Local IP"]
        case .battery: return ["Charge limit", "Open Battery Settings", "Cycle count", "Battery health", "Power adapter"]
        case .sensors: return ["Temperatures", "Fan speed", "Fans", "Package power", "Hide unnamed sensors"]
        case .ai: return ["Limits", "Claude", "ChatGPT", "OpenCode", "Antigravity", "Limit resets", "Pace marks"]
        }
    }

    /// The AppSettings keys the Overview page's Edit has a control for.
    public static let overviewKeys = ["overviewOrder", "hiddenTiles", "fansTileAfter", "fansTileHidden"]

    /// The keys the Overview page and the hardware pages have a control for; with the panes' keys and
    /// the internal ones, every stored key (guard: `everySettingBelongsToAPane`).
    public static var pageKeys: [String] { overviewKeys + (hardware + [.ai]).flatMap(optionKeys) }

    /// The first of `terms` that contains the query (ignoring case and accents).
    static func first(_ query: String, in terms: [String]) -> String? {
        terms.first { $0.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    /// What a search lists, in the sidebar's order (`hardware`: the pages this Mac has). A page whose
    /// name matches says no more; one found by an option names it.
    static func matching(_ query: String, hardware: [OverviewPart] = HeronPage.hardware) -> [Match] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        func match(_ page: HeronPage, _ terms: [String]) -> Match? {
            if first(q, in: [page.title]) != nil { return Match(page: page) }
            return first(q, in: terms).map { Match(page: page, term: $0) }
        }
        var found: [Match] = []
        if let overview = match(.overview, []) {
            found.append(overview)
        } else if let term = first(q, in: overviewEditTerms) {
            found.append(Match(page: .overview, options: true, term: term))
        }
        found += hardware.compactMap { match(.section($0), terms($0)) }
        found += [match(.aiUsage, terms(.ai))].compactMap { $0 }
        return found + SettingsPane.sidebar.compactMap { match(.pane($0), $0.searchTerms) }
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

// MARK: - Pane parts

/// A title (and a note under it) on the left, a control on the right. Every row but the first
/// in its card draws the line above it.
struct SettingsRow<Control: View>: View {
    var title: String
    var subtitle: String?
    var first = false
    var minHeight: CGFloat = 38
    /// The control on its own line under the text: a wide control next to a long note would
    /// squeeze the note into a narrow column.
    var stacked = false
    @ViewBuilder var control: Control

    var body: some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 14))
        layout {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                if let subtitle {
                    Text(Units.keepTogether(subtitle)).font(.system(size: 11)).foregroundStyle(Theme.muted).monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .layoutPriority(1)
            if !stacked { Spacer(minLength: 8) }
            control
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 6)
        .frame(minHeight: minHeight)
        .overlay(alignment: .top) { if !first { DashedRule() } }
        .accessibilityElement(children: .contain)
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

/// "PREVIEW · CPU PANEL": a small caption in capitals.
struct SettingsCaption: View {
    var text: String
    var size: CGFloat = 11
    init(_ text: String, size: CGFloat = 11) { self.text = text; self.size = size }
    var body: some View {
        Text(text.uppercased()).font(.system(size: size, weight: .semibold)).tracking(Paper.labelTracking * size).foregroundStyle(Theme.muted)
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
