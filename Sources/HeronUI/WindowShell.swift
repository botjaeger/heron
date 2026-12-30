import HeronCore
import SwiftUI

// The Heron window's frame (Apple HIG boards): the sidebar on the paper stock, and the header every
// page has: a small-caps line over the title, the page's own controls, then the search.

// MARK: - Sidebar

/// The Heron window's sidebar: Overview; Hardware (one row per page this Mac has a reading for);
/// Accounts › AI Usage; Settings, one row per pane. It scrolls when the window is short.
struct WindowSidebar: View {
    /// The page shown; nil while About is in its place.
    var selection: HeronPage?
    var snapshot: Snapshot
    var hide: () -> Void
    var open: (HeronPage) -> Void

    static let width: CGFloat = 212
    /// The band the traffic lights sit in; the title bar with its empty toolbar is as tall.
    static let band: CGFloat = 52

    /// The hardware rows: every page but Battery on a Mac without one (`OverviewSection.parts`).
    static func hardware(_ s: Snapshot) -> [OverviewPart] {
        OverviewSection.parts(order: HeronPage.hardware, hidden: [], snapshot: s)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer(minLength: 0)
                SidebarButton(title: "Hide Sidebar", action: hide)
            }
            .padding(.trailing, 6)
            .frame(height: Self.band)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    row(.overview)
                    groupLabel("Hardware")
                    ForEach(Self.hardware(snapshot)) { row(.section($0)) }
                    groupLabel("Accounts")
                    row(.aiUsage)
                    groupLabel("Settings")
                    ForEach(SettingsPane.sidebar) { row(.pane($0)) }
                }
                .padding(.leading, 4).padding(.trailing, 6).padding(.top, 2).padding(.bottom, 14)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.never)
        }
        .padding(.leading, 8)
        .frame(width: Self.width + 8)
        .frame(maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sidebar")
    }

    /// "HARDWARE", "ACCOUNTS": small caps over a group.
    private func groupLabel(_ text: String) -> some View {
        SettingsCaption(text).padding(.horizontal, 10).padding(.top, 16).padding(.bottom, 6)
            .accessibilityAddTraits(.isHeader)
    }

    private func row(_ page: HeronPage) -> some View {
        SidebarRow(page: page, on: page == selection) { open(page) }
    }
}

/// One page of the sidebar; the chosen one is a sheet lying on the stock.
private struct SidebarRow: View {
    var page: HeronPage
    var on: Bool
    var action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                HeronIconView(page.icon, size: 16).foregroundStyle(page.tint).frame(width: 16)
                Text(page.title).font(.system(size: 13, weight: on ? .semibold : .regular)).foregroundStyle(Color.primary).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background {
                if on {
                    RoundedRectangle(cornerRadius: PageMetrics.cardRadius).fill(Theme.sheet).paperShadow(radius: PageMetrics.cardRadius)
                } else if hovered {
                    RoundedRectangle(cornerRadius: PageMetrics.cardRadius).fill(Color.primary.opacity(0.06))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Hides or shows the sidebar (View › Hide Sidebar, ⌃⌘S).
struct SidebarButton: View {
    var title: String
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HeronIconView(.sidebar, size: 16).frame(width: 30, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(FadedIconStyle())
        .help(title)
        .accessibilityLabel(title)
    }
}

// MARK: - Header

/// The header of every page: its line and title, its own controls, the search. A narrow window has
/// no room for the search field: ⌘F puts it in place of the page's controls.
struct WindowHeader<Controls: View>: View {
    var label: String
    var title: String
    @Binding var query: String
    /// The page's width.
    var width: CGFloat
    /// The sidebar is hidden: the traffic lights and its button sit left of the title.
    var showSidebar: (() -> Void)?
    /// In full screen there are no traffic lights to leave room for.
    var fullScreen: Bool
    /// Opens the marked result.
    var submit: () -> Void
    /// Moves the mark in the results.
    var move: (Int) -> Void
    @ViewBuilder var controls: Controls
    @Environment(AppServices.self) private var services
    @FocusState private var searching: Bool
    @State private var finding = false

    static var height: CGFloat { 66 }
    /// The search field always shows from this width.
    static var searchFits: CGFloat { 640 }

    var body: some View {
        let roomy = width >= Self.searchFits
        HStack(spacing: 10) {
            if let showSidebar {
                Button(action: showSidebar) { HeronIconView(.sidebar, size: 16) }
                    .buttonStyle(HeaderIconStyle())
                    .help("Show Sidebar").accessibilityLabel("Show Sidebar")
                    .padding(.leading, fullScreen ? 0 : 66)
            }
            VStack(alignment: .leading, spacing: 0) {
                SettingsCaption(label).lineLimit(1).truncationMode(.tail)
                Text(title).font(Theme.display(24)).lineLimit(1).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 4)
            if roomy || !finding { controls.layoutPriority(1) }
            if roomy || finding {
                SearchWell(query: $query, focus: $searching, submit: submit)
                    .onKeyPress(.downArrow) {
                        move(1); return .handled
                    }
                    .onKeyPress(.upArrow) {
                        move(-1); return .handled
                    }
            }
        }
        .padding(.leading, 18).padding(.trailing, 12)
        .frame(height: Self.height)
        .onChange(of: services.findRequests) { _, _ in
            finding = true
            // After the field is in the window, or there is nothing to focus.
            DispatchQueue.main.async { searching = true }
        }
        .onChange(of: searching) { _, now in if !now, query.isEmpty { finding = false } }
    }
}

/// What the search found, under the field: pages and panes; a click or Return opens one.
struct SearchResults: View {
    var found: [HeronPage.Match]
    var query: String
    var marked: Int
    var open: (HeronPage.Match) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if found.isEmpty {
                Text("No results for “\(query.trimmingCharacters(in: .whitespacesAndNewlines))”")
                    .font(.system(size: 13)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10).padding(.vertical, 7)
            }
            ForEach(Array(found.enumerated()), id: \.element.page) { i, match in
                Button {
                    open(match)
                } label: {
                    HStack(spacing: 9) {
                        HeronIconView(match.page.icon, size: 15).foregroundStyle(match.page.tint).frame(width: 16)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(match.page.title).font(.system(size: 13)).foregroundStyle(Color.primary).lineLimit(1)
                            if let term = match.term { Text(term).font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1) }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .frame(minHeight: 30)
                    .background { if i == marked { RoundedRectangle(cornerRadius: 5).fill(Theme.settingsSelection) } }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(i == marked ? .isSelected : [])
            }
        }
        .padding(5)
        .frame(width: 230)
        .paperSheet(Theme.sheet, radius: 8)
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.rule, lineWidth: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Search results")
    }
}

extension HeronPage {
    var icon: HeronIcon {
        switch self {
        case .overview: return .overview
        case .section(let part): return part.icon
        case .aiUsage: return .ai
        case .pane(let pane): return pane.icon
        }
    }

    /// The icon's colour: the part's own; the settings are quiet.
    var tint: Color {
        switch self {
        case .overview: return Theme.navyText
        case .section(let part): return part.color
        case .aiUsage: return Theme.ai
        case .pane: return Theme.muted
        }
    }

    /// The small line over the title: what this Mac has.
    @MainActor func label(_ s: Snapshot, settings: AppSettings, accounts: Int) -> String {
        switch self {
        case .overview: return SystemInfo.friendlyName.replacingOccurrences(of: " · ", with: ", ")
        case .section(let part): return DetailPageModel.make(part, s, settings)?.about ?? "Hardware"
        case .aiUsage: return accounts == 0 ? "Accounts" : accounts == 1 ? "1 account" : "\(accounts) accounts"
        case .pane: return "Settings"
        }
    }
}

/// The scrolling body of a page: its content centred in the sheet, never wider than it reads well.
struct PageScroll<Content: View>: View {
    var widest: CGFloat = PageMetrics.widest
    var gap: CGFloat = PageMetrics.gap
    /// The content takes at least the height of the window, up to this (a page whose chart grows).
    var tallest: CGFloat?
    /// The content's width, for a layout that depends on it.
    @ViewBuilder var content: (CGFloat) -> Content

    var body: some View {
        GeometryReader { geo in
            let width = max(0, min(widest, geo.size.width - 2 * PageMetrics.side))
            ScrollView {
                VStack(alignment: .leading, spacing: gap) { content(width) }
                    .frame(width: width, alignment: .topLeading)
                    .frame(minHeight: tallest.map { min($0, geo.size.height - PageMetrics.top - PageMetrics.bottom) }, alignment: .topLeading)
                    .padding(.top, PageMetrics.top).padding(.bottom, PageMetrics.bottom)
                    .frame(maxWidth: .infinity)
            }
        }
        .buttonStyle(PaperButtonStyle())
    }
}

/// The header's range: 1m, 10m, 1h, 24h in a pressed-in well, the chosen one raised.
struct HeaderRangePicker: View {
    var selection: AppSettings.GraphRange
    var choose: (AppSettings.GraphRange) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(AppSettings.GraphRange.allCases, id: \.self) { range in
                let on = range == selection
                Button {
                    choose(range)
                } label: {
                    Text(range.short).font(.system(size: 13, weight: on ? .semibold : .regular)).foregroundStyle(Color.primary).lineLimit(1).fixedSize()
                        .padding(.horizontal, 8).frame(minWidth: 30, minHeight: 28)
                        .background { if on { RoundedRectangle(cornerRadius: 6).fill(Theme.settingsSegment).paperShadow(lifted: false, radius: 6) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Last \(range.name)")
                .accessibilityLabel(range.name)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .frame(height: 36)
        .background(PaperWell(radius: 8, fill: Theme.settingsSelection))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Range")
    }
}
