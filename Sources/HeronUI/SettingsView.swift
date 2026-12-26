import HeronCore
import SwiftUI

public enum SettingsPane: String, CaseIterable, Identifiable, Sendable {
    case general, menuBar, aiUsage, alerts, updates
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .general: return "General"
        case .menuBar: return "Menu Bar"
        case .aiUsage: return "AI Usage"
        case .alerts: return "Alerts"
        case .updates: return "Updates"
        }
    }
}

/// A page of the Heron window (D8): Overview, one page per hardware section, or a Settings pane.
/// AI usage, Menu bar and Alerts are pages of their own; General and Updates share the Settings
/// page, chosen by its segmented control.
public enum HeronPage: Hashable, Sendable {
    case overview
    /// A hardware page: never `.ai` (AI usage is `.pane(.aiUsage)`).
    case section(OverviewPart)
    case pane(SettingsPane)

    /// The hardware pages, in the sidebar's order.
    public static let hardware: [OverviewPart] = [.cpu, .gpu, .memory, .disk, .network, .battery, .sensors]

    /// The panes the Settings page holds, in its segmented control's order.
    public static let settingsPanes: [SettingsPane] = [.general, .updates]

    /// The sidebar row this page lights: the Settings row for any of its panes.
    var sidebarRow: HeronPage {
        if case .pane(let p) = self, Self.settingsPanes.contains(p) { return .pane(.general) }
        return self
    }

    /// The window's title for this page, as the sidebar names it.
    public var title: String {
        switch self {
        case .overview: return "Overview"
        case .section(let part): return part.pageTitle
        case .pane(let p): return Self.settingsPanes.contains(p) ? "Settings" : p.pageTitle
        }
    }
}

extension OverviewPart {
    /// The hardware page's name in the Heron window ("Processor", "Sensors & fans").
    public var pageTitle: String {
        switch self {
        case .cpu: return "Processor"
        case .gpu: return "Graphics"
        case .memory: return "Memory"
        case .disk: return "Storage"
        case .network: return "Network"
        case .battery: return "Battery"
        case .sensors: return "Sensors & fans"
        case .ai: return "AI usage"
        }
    }
}

extension SettingsPane {
    /// The page's name in the Heron window's sidebar.
    var pageTitle: String {
        switch self {
        case .aiUsage: return "AI usage"
        case .menuBar: return "Menu bar"
        default: return title
        }
    }
}

/// Where the Heron window opens: a page, or a Settings pane.
public struct SettingsRoute: Hashable, Sendable {
    public var pane: SettingsPane
    /// A page that is not a Settings pane: Overview or a hardware page ("Open Heron", a panel's
    /// "Open in Heron"). Nil opens `pane`.
    public var target: HeronPage?
    /// The page the window shows.
    public var page: HeronPage { target ?? .pane(pane) }
    /// With `target`: the page opens with its options (Overview's Edit, a hardware page's Settings side).
    public var edits = false
    /// Settings › AI Usage: with an account id, that account's sheet opens over the pane.
    public var account: String?
    /// With `account`: its "Sign in again…" starts at once, in place of its sheet.
    public var signIn = false
    /// About, shown in the pane's place (the sidebar's About link, the menu's About Heron).
    public var about = false
    /// Settings › Updates scrolled to What's New (the menu's What's New, the first launch after an update).
    public var whatsNew = false
    public init(_ pane: SettingsPane) { self.pane = pane }
    public static let aboutPage: SettingsRoute = {
        var r = SettingsRoute(.general); r.about = true; return r
    }()
    public static let whatsNewPage: SettingsRoute = {
        var r = SettingsRoute(.updates); r.whatsNew = true; return r
    }()
    /// The scroll target of Settings › Updates' What's New section.
    static let whatsNewID = "whatsNew"
    /// A section's page on its Settings side ("Customize this card…").
    public static func options(_ part: OverviewPart) -> SettingsRoute {
        if part == .ai { return aiUsageSettings }
        var r = page(part); r.edits = true; return r
    }
    public static func aiUsage(account: String? = nil) -> SettingsRoute { var r = SettingsRoute(.aiUsage); r.account = account; return r }
    /// The AI usage page with that account's "Sign in again…" started (the panel's).
    public static func aiSignIn(account: String) -> SettingsRoute { var r = aiUsage(account: account); r.signIn = true; return r }
    /// Settings › AI Usage with the "Add account" sheet open (the panel's "Add account…", the smoke run).
    public static let aiUsageAdd = aiUsage(account: SettingsRoute.addAccount)
    /// The AI usage page on its Settings side, no sheet open (an account id that matches none).
    public static let aiUsageSettings = aiUsage(account: "")
    static let addAccount = "+add"
    /// The Heron window on its Overview ("Open Heron" in the popover's footer).
    public static let home: SettingsRoute = {
        var r = SettingsRoute(.general); r.target = .overview; return r
    }()
    /// A section's page in the Heron window (a panel's "Open in Heron"): its hardware page, AI
    /// usage for the AI panel.
    public static func page(_ part: OverviewPart) -> SettingsRoute {
        if part == .ai { return aiUsage() }
        var r = SettingsRoute(.general); r.target = .section(part); return r
    }
}

/// The Heron window (D8; it was the Settings window): a sidebar of pages in groups (Overview, the
/// hardware pages, Accounts › AI usage, then Menu bar, Alerts and Settings) over the machine card,
/// the page beside it on a sheet. About and What's New live here too (About in the page's place,
/// What's New in Settings › Updates), so closing the window closes them: they had windows of
/// their own that stayed open (2026-12-15).
public struct SettingsView: View {
    @Environment(Monitor.self) private var monitor
    @Environment(\.controlActiveState) private var activeState
    /// The readings the pages draw while the window is not active (D4): a still copy, so the
    /// charts stop redrawing; sampling, the menu bar and alerts go on with the live monitor.
    @State private var still: Monitor?
    @State private var page: HeronPage
    @State private var query: String
    @State private var about: Bool
    /// The page shows its options: Overview's Edit, a hardware page's Settings side. Any move to a page ends it.
    @State private var editing: Bool
    /// The item Settings › Menu Bar opens with selected.
    @State private var menuBarItem: MenuItemKind
    /// The AI account whose sheet Settings › AI Usage opens with.
    @State private var aiAccount: String?
    /// Its "Sign in again…" starts at once.
    @State private var aiSignIn: Bool
    /// Settings › Updates opens scrolled to What's New.
    private let whatsNew: Bool
    public init(
        pane: SettingsPane = .general, query: String = "", menuBarItem: MenuItemKind = .cpu,
        aiAccount: String? = nil, aiSignIn: Bool = false,
        about: Bool = false, whatsNew: Bool = false, page: HeronPage? = nil, editing: Bool = false
    ) {
        _aiAccount = State(initialValue: aiAccount)
        _aiSignIn = State(initialValue: aiSignIn)
        _page = State(initialValue: page ?? .pane(pane))
        _query = State(initialValue: query)
        _about = State(initialValue: about)
        _editing = State(initialValue: editing)
        _menuBarItem = State(initialValue: menuBarItem)
        self.whatsNew = whatsNew
    }
    public init(route: SettingsRoute) {
        self.init(
            pane: route.pane, aiAccount: route.account, aiSignIn: route.signIn, about: route.about, whatsNew: route.whatsNew, page: route.target, editing: route.edits)
    }

    /// Moves to a page of the window: About closes, and so do the options of the page left.
    /// `account`: the AI usage page's (`SettingsRoute.account`); a page opened again starts without it.
    private func go(_ to: HeronPage, editing: Bool = false, account: String? = nil) {
        page = to; self.editing = editing; about = false
        aiAccount = account; aiSignIn = false
    }

    /// A section's options on its own page (`SettingsRoute.options`), without leaving the window.
    private func goToOptions(_ part: OverviewPart) {
        let route = SettingsRoute.options(part)
        go(route.page, editing: route.edits, account: route.account)
    }

    /// The window's smallest size: the Settings panes are laid out in columns for this width.
    public static let size = CGSize(width: 900, height: 700)
    /// The window's largest size and the one it opens at (the Main mockup's window), shrunk to fit
    /// a smaller screen; between the two, the pages follow the width.
    public static let comfortableSize = CGSize(width: 1360, height: 880)
    /// The Heron window opens at its comfortable size, or as much of it as the screen holds (less
    /// the title bar), never under its smallest size.
    public static func openingSize(on screen: CGSize?) -> CGSize {
        let comfortable = comfortableSize, smallest = size
        guard let screen else { return comfortable }
        return CGSize(
            width: max(smallest.width, min(comfortable.width, screen.width - 40)),
            height: max(smallest.height, min(comfortable.height, screen.height - 60)))
    }
    /// The window's title (Window menu, ⌘-Tab): one Heron window, not "Settings".
    public static let windowTitle = "Heron"
    /// "Updates pause while Heron's window is not active": the pages draw still readings then.
    static func pauses(_ state: ControlActiveState) -> Bool { state == .inactive }

    /// The sidebar's width; the page has the rest.
    public static var sidebarWidth: CGFloat { SettingsSidebar.width }

    public var body: some View {
        HStack(spacing: 0) {
            SettingsSidebar(selection: page, query: $query, about: $about) { match in
                go(match.page, editing: match.options, account: match.page == .pane(.aiUsage) && match.options ? SettingsRoute.aiUsageSettings.account : nil)
            }
            Group {
                if about {
                    ScrollView { AboutView(inSettings: true).frame(maxWidth: .infinity) }
                } else {
                    switch page {
                    case .overview:
                        HeronOverviewPage(open: { go($0) }, options: { goToOptions($0) }, editing: $editing)
                    // Its own view per section: a page's options never carry over to another's.
                    case .section(let part):
                        let links = PageLinks(
                            menuBar: {
                                menuBarItem = $0; go(.pane(.menuBar))
                            }, overviewEdit: { go(.overview, editing: true) })
                        DetailPage(part: part, options: $editing, links: links).id(part)
                    case .pane(let pane):
                        SettingsPaneView(
                            pane: pane, menuBarItem: menuBarItem, whatsNew: whatsNew,
                            choose: HeronPage.settingsPanes.contains(pane) ? { go(.pane($0)) } : nil)
                    }
                }
            }
            .environment(still ?? monitor)
            .heronPageSheet()
        }
        .background(Theme.stock)
        .environment(\.settingsNavigate) { go(.pane($0)) }
        .environment(\.settingsShowAbout) { about = true }
        .environment(\.settingsAIAccount, aiAccount)
        .environment(\.settingsAISignIn, aiSignIn)
        .onChange(of: activeState, initial: true) { _, state in
            still = Self.pauses(state) ? (still ?? monitor.frozenCopy()) : nil
        }
        .frame(
            minWidth: Self.size.width, idealWidth: Self.comfortableSize.width, maxWidth: Self.comfortableSize.width,
            minHeight: Self.size.height, idealHeight: Self.comfortableSize.height, maxHeight: Self.comfortableSize.height
        )
        // The sidebar runs up under the title bar, as in System Settings.
        .ignoresSafeArea()
    }
}

extension View {
    /// A page of the Heron window as the window draws it: a sheet lying on the stock, beside the
    /// sidebar. heron-snap draws a page alone with it too, so a render matches the window.
    public func heronPageSheet() -> some View {
        self
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .paperSheet(Theme.sheet, radius: 6)
            .padding([.top, .bottom, .trailing], 10)
    }

    /// A page drawn alone (heron-snap): on its sheet, on the stock, as in the Heron window.
    public func heronPageAlone() -> some View {
        heronPageSheet().padding(.leading, 10).background(Theme.stock)
    }
}

/// One pane's content; also used directly by the snapshot tool.
public struct SettingsPaneView: View {
    public var pane: SettingsPane
    /// A pane at least this wide puts its cards side by side (the window at its smallest does not).
    static let wide: CGFloat = 820
    var menuBarItem: MenuItemKind
    /// Updates: open scrolled to What's New.
    var whatsNew = false
    /// The Heron window's Settings page: General and Updates under one segmented control, which
    /// switches between them. Nil draws the pane alone.
    var choose: ((SettingsPane) -> Void)?
    public init(
        pane: SettingsPane, menuBarItem: MenuItemKind = .cpu, whatsNew: Bool = false,
        choose: ((SettingsPane) -> Void)? = nil
    ) {
        self.pane = pane; self.menuBarItem = menuBarItem; self.whatsNew = whatsNew
        self.choose = choose
    }

    public var body: some View {
        // Every button without a style of its own is a paper sheet button.
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if let choose {
                        // The Settings page: its heading, General | Updates at the right.
                        PageHeading(label: "Settings", title: "Settings") {
                            HStack(spacing: 2) {
                                ForEach(HeronPage.settingsPanes) { p in
                                    PaperSegment(label: p.title, on: p == pane, size: 13, height: 28) { choose(p) }
                                }
                            }
                            .padding(3)
                            .background(PaperWell())
                            .fixedSize()
                            .accessibilityElement(children: .contain)
                            .accessibilityLabel("Settings")
                        }
                    }
                    content
                }
                .padding(.horizontal, 24).padding(.vertical, 20)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .onAppear {
                guard pane == .updates, whatsNew else { return }
                // After the first layout, or the target has no frame yet.
                DispatchQueue.main.async { proxy.scrollTo(SettingsRoute.whatsNewID, anchor: .top) }
            }
        }
        .buttonStyle(PaperButtonStyle())
    }

    @ViewBuilder private var content: some View {
        switch pane {
        case .general: GeneralPane()
        case .menuBar: MenuBarPane(selected: menuBarItem)
        case .aiUsage: AIUsagePane()
        case .alerts: AlertsPane()
        case .updates: UpdatesPane()
        }
    }
}

// MARK: - About

private struct SettingsShowAboutKey: EnvironmentKey {
    static var defaultValue: (() -> Void)? { nil }
}

extension EnvironmentValues {
    /// Shows About in the Heron window's page (General's "About Heron"). Nil outside the window.
    var settingsShowAbout: (() -> Void)? {
        get { self[SettingsShowAboutKey.self] }
        set { self[SettingsShowAboutKey.self] = newValue }
    }
}
