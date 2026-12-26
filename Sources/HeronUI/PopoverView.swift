import HeronCore
import SwiftUI

/// What clicking the Heron menu bar item opens: the overview, every section in the order
/// Edit overview gives. Each metric's detail page (`PopoverView(kind:)`) becomes its hover panel.
public struct PopoverRoot: View {
    public init() {}

    /// The hosting view's own space (y down from its top), shared by the card frames and the pointer.
    static let space = "heron.popover"

    public var body: some View {
        PopoverView(kind: .overview).coordinateSpace(.named(Self.space))
    }
}

/// One popover page. One view, eight variants: the overview, and each section's hover panel
/// (no footer; a row's history opens in its own panel beside it, `HistoryPage`).
public struct PopoverView: View {
    public var kind: PopoverKind
    /// Readings to draw instead of the monitor's latest (heron-snap's edge cases).
    var snapshot: Snapshot?
    /// heron-snap: this card drawn as under the pointer, its "…" menu drawn open (a real menu
    /// cannot be rendered off screen).
    var debugMenu: OverviewPart?
    /// Drawn in the Heron window, beside what it is made of (Edit overview, a page's Settings side): no
    /// footer, no panels; `pick` takes a click on a card.
    var preview = false
    var pick: ((OverviewPart) -> Void)?
    @Environment(Monitor.self) private var monitor
    @Environment(AppSettings.self) private var settings
    @Environment(AppServices.self) private var services
    @Environment(DetailPanels.self) private var panels: DetailPanels?
    /// Optional: views without AI accounts (tests, older hosts) draw without it.
    @Environment(AIUsageService.self) private var ai: AIUsageService?

    public init(kind: PopoverKind, snapshot: Snapshot? = nil, debugMenu: OverviewPart? = nil) {
        self.kind = kind; self.snapshot = snapshot; self.debugMenu = debugMenu
    }

    init(kind: PopoverKind, snapshot: Snapshot?, preview: Bool, pick: ((OverviewPart) -> Void)? = nil) {
        self.init(kind: kind, snapshot: snapshot)
        self.preview = preview; self.pick = pick
    }

    private var s: Snapshot { snapshot ?? monitor.snapshot }

    /// The width of the popover and of every panel.
    public static let width: CGFloat = 360
    /// The overview's padding and the gap between its cards (a panel's: 14 and 10).
    static let overviewPadding: CGFloat = 12

    /// The tallest the page may be (the screen's visible height less the popover's arrow and a
    /// margin, `StatusBarController`): past it the sections scroll under a fixed header and footer.
    /// nil (heron-snap, Settings previews, tests) draws the page at its full height.
    private var maxHeight: CGFloat? { kind == .overview ? panels?.popoverMaxHeight : panels?.panelMaxHeight }

    public var body: some View {
        page
            .frame(width: Self.width)
            .coordinateSpace(.named(DetailPanels.space))  // history rows report their frames in it
            .accessibilityElement(children: .contain)
            .accessibilityLabel(kind == .overview ? "Heron overview" : "\(title) details")
    }

    /// Header, sections, footer. With a `maxHeight` the sections sit in a scroll view: a page taller
    /// than the screen had its top cut off by macOS (2026-11-23, the overview on a 14" display).
    @ViewBuilder private var page: some View {
        if let maxHeight {
            CappedHeight(maxHeight: maxHeight) {
                VStack(alignment: .leading, spacing: kind == .overview ? 8 : 10) {
                    header.layoutPriority(1)
                    ScrollViewReader { proxy in
                        ScrollView(.vertical) { sections }
                            .scrollBounceBehavior(.basedOnSize)
                            .background {
                                GeometryReader { geo in
                                    let frame = geo.frame(in: .named(PopoverRoot.space))
                                    Color.clear
                                        .onAppear { if kind == .overview { panels?.reportViewport(frame) } }
                                        .onChange(of: frame) { _, new in if kind == .overview { panels?.reportViewport(new) } }
                                }
                            }
                            // ↑ ↓ walk the cards: the one the keyboard is on scrolls into view.
                            .onChange(of: panels?.focused) { _, part in
                                if kind == .overview, let part { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(part) } }
                            }
                    }
                    if kind == .overview { footer.layoutPriority(1) } else if kind != .ai { panelFooter.layoutPriority(1) }
                }
                .padding(kind == .overview ? Self.overviewPadding : 14)
            }
        } else {
            VStack(alignment: .leading, spacing: kind == .overview ? 8 : 10) {
                header
                sections
                if preview { EmptyView() } else if kind == .overview { footer } else if kind != .ai { panelFooter }
            }
            .padding(kind == .overview ? Self.overviewPadding : 14)
        }
    }

    /// A panel opened before Heron has its readings (`Snapshot.awaitingReadings`) keeps its size
    /// under its header and draws no numbers; the overview cards do this per card, AI usage has
    /// readings of its own.
    private var sections: some View {
        sectionContent.opacity(s.awaitingReadings && kind != .overview && kind != .ai ? 0 : 1)
    }

    @ViewBuilder private var sectionContent: some View {
        switch kind {
        case .overview: OverviewSection(snapshot: s, debugMenu: debugMenu, pick: pick)
        case .cpu: CPUSection(snapshot: s)
        case .gpu: GPUSection(snapshot: s)
        case .memory: MemorySection(snapshot: s)
        case .disk: DiskSection(snapshot: s)
        case .network: NetworkSection(snapshot: s)
        case .sensors: SensorsSection(snapshot: s)
        case .battery: BatterySection(snapshot: s)
        case .ai: AIPanelView()
        }
    }

    @ViewBuilder private var header: some View {
        if kind == .overview {
            // The mark, "Heron 1.3.0" (the version from the bundle, as About shows it) over the
            // Mac's name and uptime, and the status pill always on its own line under them, all
            // normal or not: a pill that moved beside the name when short shifted the header.
            HStack(spacing: 10) {
                HeronMark(size: 36)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("Heron").font(Theme.display(18))
                        Text(services.appVersion).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.muted).monospacedDigit()
                    }
                    .fixedSize()
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
                    StatusPill(snapshot: s)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 4).padding(.top, 4).padding(.bottom, 6)
        } else {
            // A panel: the section's icon tile, its title in the display face and a line of facts
            // under it.
            HStack(spacing: 10) {
                if let part = kind.part { IconTile(part: part, battery: s.battery, size: 30) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(Theme.display(18)).frame(maxWidth: .infinity, alignment: .leading)
                    if !subtitle.isEmpty {
                        Text(subtitle).font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.tail)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 2).padding(.bottom, 2)
        }
    }

    private var title: String { kind.title }

    /// "up 1d 4h"; nothing when the boot time cannot be read.
    private var upTime: String { SystemInfo.bootDate.map { "up \(Format.uptime(since: $0))" } ?? "" }

    private var subtitle: String {
        switch kind {
        case .overview: return [SystemInfo.friendlyName, upTime].filter { !$0.isEmpty }.joined(separator: " · ")
        case .cpu:
            let kinds = [SystemInfo.efficiencyCores.map { "\($0) efficiency" }, SystemInfo.performanceCores.map { "\($0) performance" }].compactMap { $0 }
            // "M3 Max", not "Apple M3 Max": with the brand the line ran past the panel's width.
            return "\(SystemInfo.shortChip(SystemInfo.chipName)) · \(SystemInfo.logicalCores) cores" + (kinds.count == 2 ? " (\(kinds.joined(separator: ", ")))" : "")
        case .gpu: return s.gpu?.name ?? "GPU"
        case .memory: return "\(Format.bytes(SystemInfo.physicalMemory)) unified memory"
        case .disk: return "\(s.disk?.volumes.count ?? 0) volume\(s.disk?.volumes.count == 1 ? "" : "s")"
        case .network: return [s.network?.interfaceKind, s.network?.interface].compactMap { $0 }.joined(separator: " · ")
        case .sensors: return "\(s.sensors.filter { $0.isKnown || !settings.hideUnknownSensors }.count) sensors · \(s.fans.count) fan\(s.fans.count == 1 ? "" : "s")"
        case .battery:
            guard let b = s.battery else { return "" }
            return [b.maxCapacityFraction.map { "Health \(Format.percent($0))" }, b.cycleCount.map { "\($0) cycles" }].compactMap { $0 }.joined(separator: " · ")
        case .ai: return AIText.accountsLine(ai?.accounts ?? [])
        }
    }

    private var footer: some View {
        VStack(spacing: 0) {
            if let offer = services.update.waiting { UpdateStrip(offer: offer, state: services.update) { services.showUpdate() }.padding(.bottom, 10) }
            footerButtons
        }
    }

    /// A panel's foot: "Open in Heron", its page in the Heron window (the AI panel has its own
    /// footer, whose Accounts… opens that page).
    private var panelFooter: some View {
        HStack {
            if let part = kind.part {
                Button("Open in Heron") { services.openSettings(.page(part)) }
                    .buttonStyle(.plain).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.navyText)
            }
            Spacer()
        }
        .padding(.horizontal, 2).padding(.top, 2)
    }

    /// Activity Monitor · Open Heron · Quit as paper buttons on the stock (Panels mockup).
    private var footerButtons: some View {
        HStack(spacing: 4) {
            Button("Activity Monitor") { services.openActivityMonitor() }.fixedSize()
            Spacer(minLength: 0)
            Button("Open Heron") { services.openSettings(.home) }.fixedSize()
            Button("Quit") { services.quit() }.fixedSize()
        }
        .buttonStyle(PaperButtonStyle(compact: true))
        .padding(.top, 4)
    }
}

/// Proposes its content its own height, but no more than `maxHeight`: below the cap the page is as
/// tall as it needs; above it a flexible child (the sections' scroll view) gets what is left.
struct CappedHeight: Layout {
    var maxHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let sub = subviews.first else { return .zero }
        let ideal = sub.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: ideal.width, height: min(ideal.height, maxHeight))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
    }
}
