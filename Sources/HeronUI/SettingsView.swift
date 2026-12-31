import AppKit
import HeronCore
import SwiftUI

public enum SettingsPane: String, CaseIterable, Identifiable, Sendable {
    case general, menuBar, aiUsage, alerts, updates
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .general: return "General"
        case .menuBar: return "Menu Bar"
        case .aiUsage: return "AI Accounts"
        case .alerts: return "Alerts"
        case .updates: return "Updates"
        }
    }
}

/// A page of the Heron window (D8): Overview, one page per hardware section, AI Usage, or a
/// Settings pane, each a row of the sidebar.
public enum HeronPage: Hashable, Sendable {
    case overview
    /// A hardware page: never `.ai` (that is `.aiUsage`).
    case section(OverviewPart)
    /// Every AI account's limits; the accounts and how limits show are `.pane(.aiUsage)`.
    case aiUsage
    case pane(SettingsPane)

    /// The hardware pages, in the sidebar's order.
    public static let hardware: [OverviewPart] = [.cpu, .gpu, .memory, .disk, .network, .battery, .sensors]

    /// The window's pages with a View menu item (⌘1 to ⌘9), in the sidebar's order.
    public static let viewMenu: [HeronPage] = [.overview] + hardware.map(HeronPage.section) + [.aiUsage]

    /// The page's name, in the sidebar, over the page and in the View menu.
    public var title: String {
        switch self {
        case .overview: return "Overview"
        case .section(let part): return part.pageTitle
        case .aiUsage: return OverviewPart.ai.pageTitle
        case .pane(let p): return p.title
        }
    }
}

extension OverviewPart {
    /// The hardware page's name in the Heron window ("Processor", "Sensors & Fans").
    public var pageTitle: String {
        switch self {
        case .cpu: return "Processor"
        case .gpu: return "Graphics"
        case .memory: return "Memory"
        case .disk: return "Storage"
        case .network: return "Network"
        case .battery: return "Battery"
        case .sensors: return "Sensors & Fans"
        case .ai: return "AI Usage"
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
    /// With `target`: Overview opens with its Edit.
    public var edits = false
    /// Settings › AI Accounts: with an account id, that account's sheet opens over the pane.
    public var account: String?
    /// With `account`: its "Sign in again…" starts at once, in place of its sheet.
    public var signIn = false
    /// About, shown in the page's place (the menus' About Heron).
    public var about = false
    /// Settings › Updates with the release notes open over it (the menus' What's New, the first launch after an update).
    public var whatsNew = false
    /// Settings › Alerts with a new rule open over it (File › Add Alert Rule…).
    public var addsRule = false
    public init(_ pane: SettingsPane) { self.pane = pane }
    public static let aboutPage: SettingsRoute = {
        var r = SettingsRoute(.general); r.about = true; return r
    }()
    public static let whatsNewPage: SettingsRoute = {
        var r = SettingsRoute(.updates); r.whatsNew = true; return r
    }()
    public static let addRule: SettingsRoute = {
        var r = SettingsRoute(.alerts); r.addsRule = true; return r
    }()
    /// Where a dropdown card is set up ("Customize Card…"): Menu Bar, or AI Accounts for the AI card.
    public static func options(_ part: OverviewPart) -> SettingsRoute { part == .ai ? aiUsageSettings : SettingsRoute(.menuBar) }
    /// The AI Usage page; with an account, AI Accounts with that account's sheet open.
    public static func aiUsage(account: String? = nil) -> SettingsRoute {
        var r = SettingsRoute(.aiUsage)
        if account == nil { r.target = .aiUsage } else { r.account = account }
        return r
    }
    /// AI Accounts with that account's "Sign in again…" started (the panel's).
    public static func aiSignIn(account: String) -> SettingsRoute { var r = aiUsage(account: account); r.signIn = true; return r }
    /// AI Accounts with the "Add Account" sheet open (the panel's "Add Account…", File's, the smoke run).
    public static let aiUsageAdd = aiUsage(account: SettingsRoute.addAccount)
    /// AI Accounts, no sheet open.
    public static let aiUsageSettings = SettingsRoute(.aiUsage)
    static let addAccount = "+add"
    /// The Heron window on its Overview ("Open Heron" in the popover's footer).
    public static let home: SettingsRoute = {
        var r = SettingsRoute(.general); r.target = .overview; return r
    }()
    /// Overview with its Edit (View › Edit Overview).
    public static let editOverview: SettingsRoute = {
        var r = home; r.edits = true; return r
    }()
    /// A section's page in the Heron window (a panel's "Open in Heron"): its hardware page, AI
    /// Usage for the AI panel.
    public static func page(_ part: OverviewPart) -> SettingsRoute {
        if part == .ai { return aiUsage() }
        var r = SettingsRoute(.general); r.target = .section(part); return r
    }
    /// A page of the window (the View menu).
    public static func open(_ page: HeronPage) -> SettingsRoute {
        var r = SettingsRoute(.general); r.target = page; return r
    }
}

/// The Heron window (D8; it was the Settings window): a sidebar of pages in groups (Overview, the
/// hardware pages, Accounts › AI Usage, Settings), the page beside it on a sheet under one header.
/// About and What's New live here too (About in the page's place, the release notes over Settings ›
/// Updates), so closing the window closes them: they had windows of their own that stayed open
/// (2026-12-15).
public struct SettingsView: View {
    @Environment(Monitor.self) private var monitor
    @Environment(AppSettings.self) private var settings
    @Environment(AppServices.self) private var services
    @Environment(AIUsageService.self) private var ai: AIUsageService?
    @Environment(\.controlActiveState) private var activeState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The readings the pages draw while the window is not active (D4): a still copy, so the
    /// charts stop redrawing; sampling, the menu bar and alerts go on with the live monitor.
    @State private var still: Monitor?
    @State private var page: HeronPage
    @State private var query: String
    /// The marked search result (↑ ↓, Return opens it).
    @State private var marked = 0
    @State private var about: Bool
    /// Overview shows its Edit. Any move to a page ends it.
    @State private var editing: Bool
    /// The AI accounts' sheets: added from the AI Usage page's header, AI Accounts and the panel.
    @State private var accounts = AIAccountActions()
    /// Updates' release notes and Alerts' new rule, opened by a route.
    @State private var notes: Bool
    @State private var addsRule: Bool
    /// The page's width, as laid out.
    @State private var width: CGFloat = SettingsView.comfortableSize.width - WindowSidebar.width - 16
    @State private var fullScreen = false
    private let route: SettingsRoute
    /// Readings to draw instead of the monitor's latest (heron-snap).
    private let snapshot: Snapshot?

    public init(route: SettingsRoute, query: String = "", snapshot: Snapshot? = nil) {
        self.route = route; self.snapshot = snapshot
        _page = State(initialValue: route.page)
        _query = State(initialValue: query)
        _about = State(initialValue: route.about)
        _editing = State(initialValue: route.edits)
        _notes = State(initialValue: route.whatsNew)
        _addsRule = State(initialValue: route.addsRule)
    }
    public init(pane: SettingsPane = .general, query: String = "") { self.init(route: SettingsRoute(pane), query: query) }

    /// Moves to a page of the window: About closes, and so does Overview's Edit.
    private func go(_ to: HeronPage, editing: Bool = false) {
        page = to; self.editing = editing; about = false; query = ""
    }

    /// The open window goes where a menu or the popover sends it.
    private func follow(_ r: SettingsRoute) {
        go(r.page, editing: r.edits)
        about = r.about; notes = r.whatsNew; addsRule = r.addsRule
        accounts.open(r, ai: ai, services: services)
    }

    /// The window's smallest size.
    public static let size = CGSize(width: 760, height: 560)
    /// The size the window opens at, shrunk to fit a smaller screen; the pages follow the width.
    public static let comfortableSize = CGSize(width: 1180, height: 760)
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

    /// Room round the page's sheet.
    static let margin: CGFloat = 8

    private var hidesSidebar: Bool { settings.sidebarHidden }

    public var body: some View {
        let s = snapshot ?? (still ?? monitor).snapshot
        HStack(spacing: 0) {
            if !hidesSidebar {
                WindowSidebar(selection: about ? nil : page, snapshot: s, hide: { toggleSidebar() }, open: { go($0) })
                    .transition(.move(edge: .leading))
            }
            sheet(s)
        }
        .background(Theme.stock)
        .environment(accounts)
        .modifier(AIAccountSheets(actions: accounts))
        .onAppear { accounts.open(route, ai: ai, services: services) }
        .onChange(of: services.routeRequests) { _, _ in if let r = services.requestedRoute { follow(r) } }
        .onChange(of: query) { _, _ in marked = 0 }
        .onChange(of: activeState, initial: true) { _, state in
            still = Self.pauses(state) ? (still ?? monitor.frozenCopy()) : nil
            if still == nil { monitor.refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { _ in fullScreen = true }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willExitFullScreenNotification)) { _ in fullScreen = false }
        .frame(minWidth: Self.size.width, maxWidth: .infinity, minHeight: Self.size.height, maxHeight: .infinity)
        // The sidebar runs up under the title bar, as in System Settings.
        .ignoresSafeArea()
    }

    private func toggleSidebar() {
        Motion.perform(Motion.quick, reduce: reduceMotion) { settings.sidebarHidden.toggle() }
    }

    // MARK: The page's sheet

    private func sheet(_ s: Snapshot) -> some View {
        let found = HeronPage.matching(query, hardware: WindowSidebar.hardware(s))
        let searched = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(spacing: 0) {
            WindowHeader(
                label: about ? "Heron" : page.label(s, settings: settings, accounts: ai?.accounts.count ?? 0), title: about ? "About Heron" : page.title,
                query: $query, width: width, showSidebar: hidesSidebar ? { toggleSidebar() } : nil, fullScreen: fullScreen,
                submit: { if found.indices.contains(marked) { open(found[marked]) } },
                move: { marked = min(max(0, marked + $0), max(0, found.count - 1)) },
                controls: { if !about { PageControls(page: page, editing: $editing, open: { go($0) }) } })
            content(s)
        }
        .environment(still ?? monitor)
        .overlay(alignment: .topTrailing) {
            if searched {
                ZStack(alignment: .topTrailing) {
                    // A click beside the results closes them.
                    Color.clear.contentShape(Rectangle()).onTapGesture { query = "" }.padding(.top, WindowHeader<EmptyView>.height)
                        .accessibilityHidden(true)
                    SearchResults(found: found, query: query, marked: marked, open: open).padding(.top, 56).padding(.trailing, 14)
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            width = $0
        }
        .heronPageSheet(leading: hidesSidebar ? Self.margin : 0)
    }

    private func open(_ match: HeronPage.Match) { go(match.page, editing: match.options) }

    @ViewBuilder private func content(_ s: Snapshot) -> some View {
        if about {
            ScrollView { AboutView(inSettings: true).frame(maxWidth: .infinity) }
        } else {
            switch page {
            case .overview: HeronOverviewPage(open: { go($0) }, editing: $editing, snapshot: snapshot)
            // Its own view per section: what one page's chart draws never carries over to another's.
            case .section(let part): DetailPage(part: part, snapshot: snapshot).id(part)
            case .aiUsage: AIUsagePage()
            case .pane(let pane): SettingsPaneView(pane: pane, notes: $notes, addsRule: $addsRule).id(pane)
            }
        }
    }
}

/// The page's own controls in the header: Overview's Edit, a hardware page's range and View
/// Options, AI Usage's Add Account and View Options. A Settings pane has none.
struct PageControls: View {
    var page: HeronPage
    @Binding var editing: Bool
    var open: (HeronPage) -> Void
    @Environment(AppSettings.self) private var settings
    @Environment(AIAccountActions.self) private var accounts: AIAccountActions?

    var body: some View {
        HStack(spacing: 10) {
            switch page {
            case .overview:
                if editing {
                    Button("Done") { editing = false }.buttonStyle(PaperButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
                } else {
                    Button("Edit") { editing = true }.buttonStyle(PaperButtonStyle()).help("Choose the tiles and their order")
                }
            case .section(let part):
                HeaderRangePicker(selection: settings.graphRange) { settings.graphRange = $0 }
                HeaderMenu(icon: .viewOptions, title: "View Options") { ViewOptions(part: part) { open(.pane(.menuBar)) } }
            case .aiUsage:
                HeaderIconButton(icon: .plus, title: "Add Account…") { accounts?.add() }
                HeaderMenu(icon: .viewOptions, title: "View Options") { ViewOptions(part: .ai) { open(.pane(.menuBar)) } }
            case .pane: EmptyView()
            }
        }
        .fixedSize()
    }
}

/// View Options: what the page and its panel show, then the way to the menu bar's settings.
struct ViewOptions: View {
    var part: OverviewPart
    var menuBar: () -> Void
    @Environment(AppSettings.self) private var settings
    @Environment(Monitor.self) private var monitor: Monitor?

    var body: some View {
        @Bindable var settings = settings
        switch part {
        case .cpu:
            Toggle("Show Cores", isOn: $settings.showCores)
            Toggle("Show Top Processes", isOn: $settings.showCPUProcesses)
        case .memory: Toggle("Show Largest Apps", isOn: $settings.showMemoryProcesses)
        case .network:
            Toggle("Show Public IP Address", isOn: $settings.showPublicIP)
            Toggle("Show Rates in Bits", isOn: $settings.networkInBits)
        case .disk:
            Toggle("Hide Disk Images", isOn: $settings.hideDiskImages)
            Section("Drives in the Overview") {
                ForEach(monitor?.snapshot.disk?.volumes ?? []) { volume in
                    Toggle(
                        volume.name,
                        isOn: Binding(
                            get: { DriveSummary.isChosen(volume, settings.overviewDrives) },
                            set: { settings.setDriveInOverview(volume, $0) }))
                }
            }
        case .sensors: Toggle("Hide Unnamed Sensors", isOn: $settings.hideUnknownSensors)
        case .ai: Toggle("Show Pace Marks", isOn: $settings.aiUsage.paceMarks)
        case .gpu, .battery: EmptyView()
        }
        if part != .gpu, part != .battery { Divider() }
        Button("Menu Bar Settings", action: menuBar)
    }
}

extension HeronPage {
    /// The AppSettings keys a hardware page has a control for (its View Options and range).
    static func optionKeys(_ part: OverviewPart) -> [String] {
        switch part {
        case .cpu: return ["showCores", "showCPUProcesses", "graphRange"]
        case .memory: return ["showMemoryProcesses", "graphRange"]
        case .network: return ["networkInBits", "showPublicIP", "graphRange"]
        case .disk: return ["hideDiskImages", "overviewDrives", "graphRange"]
        case .sensors: return ["hideUnknownSensors", "graphRange"]
        case .gpu, .battery: return ["graphRange"]
        case .ai: return ["aiUsage"]
        }
    }
}

extension View {
    /// A page of the Heron window as the window draws it: a sheet lying on the stock, beside the
    /// sidebar.
    func heronPageSheet(leading: CGFloat) -> some View {
        self
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .paperSheet(Theme.sheet, radius: 6)
            .padding([.top, .bottom, .trailing], SettingsView.margin)
            .padding(.leading, leading)
    }
}

/// One pane's content under the window's header.
public struct SettingsPaneView: View {
    public var pane: SettingsPane
    /// Updates: the release notes are open over it. Alerts: a new rule is.
    @Binding var notes: Bool
    @Binding var addsRule: Bool
    public init(pane: SettingsPane, notes: Binding<Bool> = .constant(false), addsRule: Binding<Bool> = .constant(false)) {
        self.pane = pane; _notes = notes; _addsRule = addsRule
    }

    public var body: some View {
        // Every button without a style of its own is a paper sheet button.
        PageScroll(widest: PageMetrics.settingsWidth, gap: 22) { _ in
            switch pane {
            case .general: GeneralPane()
            case .menuBar: MenuBarPane()
            case .aiUsage: AIAccountsPane()
            case .alerts: AlertsPane(addsRule: $addsRule)
            case .updates: UpdatesPane(notes: $notes)
            }
        }
    }
}
