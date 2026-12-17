import HeronCore
import SwiftUI

// MARK: - Overview

/// Settings › Overview (Main mockup): the overview's tiles in order on one sheet (drag a row to
/// move it, the switch to hide it; ⌥⌘↑ ↓ and VoiceOver's actions move the selected one), the
/// selected tile's options on the sheet beside it.
struct OverviewPane: View {
    @Environment(AppSettings.self) private var settings
    @Environment(Monitor.self) private var monitor
    @Environment(AppServices.self) private var services
    @Environment(\.settingsNavigate) private var navigate
    @Environment(AIUsageService.self) private var ai: AIUsageService?
    @State private var selected: OverviewPart
    @State private var dragging: OverviewPart?
    /// The row the dragged one would land on: the insert line is drawn over it.
    @State private var over: OverviewPart?

    /// `dragging` and `over`: a drag under way, for heron-snap.
    init(selected: OverviewPart, dragging: OverviewPart? = nil, over: OverviewPart? = nil) {
        _selected = State(initialValue: selected)
        _dragging = State(initialValue: dragging)
        _over = State(initialValue: over)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            tileList.frame(maxWidth: .infinity, alignment: .top)
            selectedTile.frame(maxWidth: .infinity, alignment: .top)
        }
        .background { reorderShortcuts }
    }

    // MARK: The tiles

    private var tileList: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                SettingsCaption("At a glance · in order")
                Spacer(minLength: 8)
                Text("At least one tile stays in the overview").font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(.bottom, 6)
            ForEach(settings.overviewOrder) { tileRow($0) }
            Button("Restore defaults") { settings.restoreOverviewDefaults() }
                .help("Puts the tiles, their order and options back as Heron ships them")
                .padding(.top, 10)
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .paperSheet(Theme.sheet)
        .dragReorderList(dragging: $dragging, over: $over)
    }

    /// The row's second line: what the tile shows, the number of temperatures, or why a hidden
    /// one still matters.
    static func hint(_ part: OverviewPart, settings: AppSettings) -> String {
        if settings.isHidden(part) { return Self.hiddenNote }
        switch part {
        case .cpu: return "Load, user and system"
        case .gpu: return "Utilisation"
        case .memory: return "Used, pressure"
        case .network: return "Download, upload"
        case .disk: return "Startup disk"
        case .sensors: return settings.sensorCard.count == 1 ? "1 temperature" : "\(settings.sensorCard.count) temperatures"
        case .ai: return AIOverviewControls.hint(settings.aiUsage)
        default: return "Charge, health"
        }
    }

    /// A hidden tile's line: hiding it only takes it out of the overview.
    static let hiddenNote = "Hidden. The menu bar and alerts still read it."

    /// Whether the switch may not hide `part`: it is the last tile the overview draws (Battery on a
    /// Mac without one, and AI usage without an account, are not drawn, so they never count).
    static func isLocked(_ part: OverviewPart, order: [OverviewPart], hidden: Set<OverviewPart>, snapshot: Snapshot, ai: Bool) -> Bool {
        guard !hidden.contains(part) else { return false }
        return OverviewSection.parts(order: order, hidden: hidden, snapshot: snapshot, ai: ai) == [part]
            || order.filter { !hidden.contains($0) }.count == 1
    }

    private func tileRow(_ part: OverviewPart) -> some View {
        let on = part == selected
        let hidden = settings.isHidden(part)
        let order = settings.overviewOrder
        // The last visible tile can't be hidden: an empty overview would only show the footer.
        // Visible means drawn: Battery on a Mac without one, or AI usage without an account, is not.
        let locked = Self.isLocked(part, order: order, hidden: settings.hiddenSections, snapshot: monitor.snapshot, ai: !(ai?.accounts.isEmpty ?? true))
        return HStack(spacing: 10) {
            GripDots()
            Button {
                selected = part
            } label: {
                VStack(alignment: .leading, spacing: 0) {
                    Text(part.title).font(.system(size: 14, weight: .semibold))
                    Text(Self.hint(part, settings: settings)).font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(hidden ? "\(part.title), hidden" : part.title)
            .accessibilityAddTraits(on ? .isSelected : [])
            SettingsSwitch(
                title: "Show \(part.title) in the overview",
                isOn: Binding(
                    get: { !settings.isHidden(part) },
                    set: {
                        settings.setHidden(part, !$0); selected = part
                    })
            )
            .disabled(locked)
            .opacity(locked ? 0.45 : 1)
            .help(locked ? "At least one tile stays in the overview" : "")
        }
        .padding(.horizontal, 6).padding(.vertical, 5)
        .background { if on { PaperWell(radius: Paper.radius) } }
        .help("Drag to reorder, or select it and press ⌥⌘↑ or ⌥⌘↓")
        .dragReorder(part, payload: part.rawValue, dragging: $dragging, over: $over) { from, to in
            settings.setOverviewOrder(OverviewArrange.move(settings.overviewOrder, from, onto: to)); selected = from
        }
        .contextMenu {
            Button("Move Up") { step(part, by: -1) }.disabled(order.first == part)
            Button("Move Down") { step(part, by: 1) }.disabled(order.last == part)
            Button(hidden ? "Show in the Overview" : "Hide from the Overview") { settings.setHidden(part, !hidden) }.disabled(locked)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Move up") { step(part, by: -1) }
        .accessibilityAction(named: "Move down") { step(part, by: 1) }
    }

    private func step(_ part: OverviewPart, by offset: Int) {
        settings.setOverviewOrder(OverviewArrange.step(settings.overviewOrder, part, by: offset))
    }

    /// ⌥⌘↑ and ⌥⌘↓ move the selected tile: the keyboard's way to reorder.
    private var reorderShortcuts: some View {
        let part = selected
        return ZStack {
            Button("Move \(part.title) up") { step(part, by: -1) }.keyboardShortcut(.upArrow, modifiers: [.command, .option])
            Button("Move \(part.title) down") { step(part, by: 1) }.keyboardShortcut(.downArrow, modifiers: [.command, .option])
        }
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: The selected tile

    /// "1st of 6 in the overview"; a hidden tile, and Battery on a Mac without one, say why the
    /// overview leaves them out.
    static func position(of part: OverviewPart, order: [OverviewPart], hidden: Set<OverviewPart>, snapshot: Snapshot, ai: Bool = false) -> String {
        if hidden.contains(part) { return hiddenNote }
        let shown = OverviewSection.parts(order: order, hidden: hidden, snapshot: snapshot, ai: ai)
        guard let index = shown.firstIndex(of: part) else {
            return part == .ai ? "Shows once an AI account is added." : "This Mac has no battery, so the popover leaves it out."
        }
        let ordinals = ["1st", "2nd", "3rd"]
        let place = index < ordinals.count ? ordinals[index] : "\(index + 1)th"
        return "\(place) of \(shown.count) in the popover"
    }

    private var selectedTile: some View {
        let part = selected
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                SettingsCaption("Selected tile")
                Text(part.title).font(Theme.display(22)).lineLimit(1)
                Text(Self.position(of: part, order: settings.overviewOrder, hidden: settings.hiddenSections, snapshot: monitor.snapshot, ai: !(ai?.accounts.isEmpty ?? true)))
                    .font(.system(size: 12)).foregroundStyle(Theme.muted).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
            controls(part)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 22).padding(.vertical, 18)
        .paperSheet(Theme.sheet)
    }

    @ViewBuilder private func controls(_ part: OverviewPart) -> some View {
        @Bindable var settings = settings
        VStack(alignment: .leading, spacing: 0) {
            switch part {
            case .cpu:
                ColumnCaption("In the panel")
                OptionCard {
                    OptionRow(title: "Show logical cores", hint: "A ring per core, efficiency and performance apart", first: true) {
                        SettingsSwitch(title: "Show logical cores", isOn: $settings.showCores)
                    }
                    OptionRow(title: "Show top processes", hint: "The five apps using the most CPU") {
                        SettingsSwitch(title: "Show top processes", isOn: $settings.showCPUProcesses)
                    }
                }
            case .gpu:
                note("Nothing else to set for GPU.")
            case .memory:
                ColumnCaption("In the panel")
                OptionCard {
                    OptionRow(title: "Show top processes", hint: "The five apps using the most memory", first: true) {
                        SettingsSwitch(title: "Show top processes", isOn: $settings.showMemoryProcesses)
                    }
                }
            case .network:
                ColumnCaption("Card and panel")
                OptionCard {
                    OptionRow(title: "Units", hint: unitHint, first: true) {
                        SettingsSegments(title: "Units", selection: $settings.networkInBits, options: [(false, "Bytes"), (true, "Bits")])
                    }
                }
                ColumnCaption("In the panel").padding(.top, 10)
                OptionCard {
                    OptionRow(title: "Public IP look-up", hint: "Adds Look up. Heron asks api.ipify.org only when you click it.", first: true) {
                        SettingsSwitch(title: "Public IP look-up", isOn: $settings.showPublicIP)
                    }
                }
            case .disk:
                ColumnCaption("In the panel")
                OptionCard {
                    OptionRow(title: "Hide disk images", hint: "Installers and mounted .dmg files stay out of the list", first: true) {
                        SettingsSwitch(title: "Hide disk images", isOn: $settings.hideDiskImages)
                    }
                }
            case .sensors:
                sensorControls
            case .battery:
                batteryControls
            case .ai:
                AIOverviewControls()
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(Theme.muted).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
    }

    /// "Bytes per second, like file sizes: 31 KB/s", with this Mac's download speed.
    private var unitHint: String {
        let down = monitor.snapshot.network?.downBytesPerSecond
        let bits = settings.networkInBits
        let base = bits ? "Bits per second, like your internet plan" : "Bytes per second, like file sizes"
        return down.map { "\(base): \(Format.rate($0, bits: bits))" } ?? base
    }

    // MARK: Sensors and Battery

    @ViewBuilder private var sensorControls: some View {
        @Bindable var settings = settings
        let s = monitor.snapshot
        let unnamed = monitor.unnamedSensorCount
        HStack {
            ColumnCaption("On the card", bottom: 0)
            Spacer(minLength: 4)
            Text("\(settings.sensorCard.count) of \(SensorCardItem.limit)").font(.system(size: 11)).foregroundStyle(Theme.muted).monospacedDigit()
        }
        .frame(height: 16)
        .padding(.bottom, 6)
        SensorCardPills(available: SensorSummary.cardItems(in: s))
        OptionCard {
            OptionRow(title: "Fan speed", hint: "In the title row", first: true) {
                SettingsSwitch(title: "Show fan speed on the card", isOn: $settings.sensorCardFans)
            }
            OptionRow(title: "Name the hottest", hint: SensorSummary.hottestName(in: s).map { "“Hottest · \($0)”" } ?? "Its name on the card, not in the menu bar") {
                SettingsSwitch(title: "Name the hottest sensor", isOn: $settings.nameHottest)
            }
        }
        .padding(.top, 8)
        ColumnCaption("In the panel").padding(.top, 10)
        OptionCard {
            OptionRow(title: "Hide unnamed", hint: unnamed > 0 ? "\(unnamed) more, such as Tp0b" : "Sensors Heron can’t name, such as Tp0b", first: true) {
                SettingsSwitch(title: "Hide sensors without a name", isOn: $settings.hideUnknownSensors)
            }
            ForEach(s.fans, id: \.id) { fan in
                HStack(spacing: 6) {
                    Text(fan.name).lineLimit(1)
                    Spacer(minLength: 4)
                    (Text(Format.rpm(fan.rpm).replacingOccurrences(of: " rpm", with: "")).fontWeight(.semibold).foregroundStyle(Color.primary)
                        + Text(" rpm" + (fan.maxRPM > 0 ? " · \(Format.percent(fan.rpm / fan.maxRPM))" : "")).foregroundStyle(Theme.muted))
                        .lineLimit(1)
                }
                .font(.system(size: 12)).monospacedDigit()
                .padding(.vertical, 8)
                .frame(minHeight: 32)
                .overlay(alignment: .top) { DashedRule() }
                .accessibilityElement(children: .combine)
            }
            if !s.fans.isEmpty {
                Text("macOS controls the fans; Heron only reads them.")
                    .font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
                    .overlay(alignment: .top) { DashedRule() }
            }
        }
    }

    @ViewBuilder private var batteryControls: some View {
        // Only what Heron could read: no charge limit on a Mac without a battery or when the
        // charge-limit setting was unreadable.
        if let b = monitor.snapshot.battery, b.present, b.chargeLimit != nil || b.chargeLimitKnown {
            OptionCard {
                OptionRow(
                    title: "Charge limit · \(b.chargeLimit.map { Format.percent($0) } ?? "Off")", hint: "Set by macOS in System Settings › Battery › Charging", first: true
                ) {
                    Button("Open Battery Settings…") { services.openURL(AppServices.batterySettings) }.fixedSize()
                }
            }
            .padding(.bottom, 8)
        }
        note("Nothing else to set for Battery.")
        SettingsLink(title: "Battery notifications are in Alerts ›") { navigate?(.alerts) }
            .font(.system(size: 12))
            .accessibilityLabel("Open Alerts for battery notifications")
            .padding(.top, 2)
    }
}

/// The small caps over a column of Settings › Overview.
struct ColumnCaption: View {
    var text: String
    var bottom: CGFloat = 6
    init(_ text: String, bottom: CGFloat = 6) { self.text = text; self.bottom = bottom }
    var body: some View { SettingsCaption(text).frame(height: 16).padding(.bottom, bottom) }
}

/// The selected tile's options in Settings › Overview: rows between dashed rules, on the sheet.
struct OptionCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A title and hint that wrap in the narrow column, the control on the right.
struct OptionRow<Control: View>: View {
    var title: String
    var hint: String
    var first = false
    @ViewBuilder var control: Control

    /// Narrower than this, the words break mid-word ("Card show / s"): the control goes under them.
    static var textMinWidth: CGFloat { 150 }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                words.frame(minWidth: Self.textMinWidth, maxWidth: .infinity, alignment: .leading)
                control
            }
            VStack(alignment: .leading, spacing: 8) {
                words.frame(maxWidth: .infinity, alignment: .leading)
                control
            }
        }
        .padding(.vertical, 12)
        .overlay(alignment: .top) { if !first { DashedRule() } }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 14, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            Text(Units.keepTogether(hint)).font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Settings › Overview › Sensors › "On the card": the picked temperatures first, numbered in their
/// order, then the rest with a "+". Up to five; the last one cannot be unpicked.
private struct SensorCardPills: View {
    var available: [SensorCardItem]
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let picked = settings.sensorCard
        let rest = available.filter { !picked.contains($0) }
        WrapLayout(spacing: 8) {
            ForEach(picked.filter(available.contains) + rest, id: \.self) { item in
                SensorCardPill(item: item, order: picked.firstIndex(of: item), pickedCount: picked.count) {
                    settings.sensorCard = SensorCardItem.toggled(settings.sensorCard, item)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Temperatures on the card")
    }
}

/// One pill of `SensorCardPills`. Its own view, with each value worked out apart: written as one
/// chain inside the `ForEach`, Swift 6.3 (Xcode 26) gave up type-checking it (release build,
/// 2026-11-26).
private struct SensorCardPill: View {
    var item: SensorCardItem
    /// Its place among the picked temperatures; nil when it is not on the card.
    var order: Int?
    var pickedCount: Int
    var toggle: () -> Void

    private var full: Bool { order == nil && pickedCount >= SensorCardItem.limit }
    private var mark: String { order.map { String($0 + 1) } ?? "+" }
    private var ink: Color {
        if order != nil { return .white }
        return full ? Theme.muted : Color.primary
    }
    private var markInk: Color { order == nil ? Theme.muted : .white }
    private var hint: String {
        if full { return "Up to 5 temperatures" }
        if order != nil && pickedCount == 1 { return "The card keeps at least one temperature" }
        return ""
    }
    private var spoken: String { order.map { "\($0 + 1) of \(pickedCount)" } ?? "Not shown" }
    private var traits: AccessibilityTraits { order == nil ? [] : .isSelected }

    var body: some View {
        Button(action: toggle) { label }
            .buttonStyle(.plain)
            .disabled(full)
            .help(hint)
            .accessibilityLabel(item.title)
            .accessibilityValue(spoken)
            .accessibilityAddTraits(traits)
    }

    private var label: some View {
        // The Menu bar page's chips: navy when on the card, a sheet otherwise.
        HStack(spacing: 6) {
            Text(item.title).font(.system(size: 13, weight: order == nil ? .regular : .semibold))
            Text(mark).font(.system(size: 11, weight: .bold)).monospacedDigit()
                .opacity(order == nil ? 1 : 0.85)
                .foregroundStyle(markInk)
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 12).frame(height: 30)
        .paperSheet(order == nil ? Theme.sheet : Theme.navy, lifted: false)
        .opacity(full ? 0.45 : 1)
        .contentShape(Rectangle())
    }
}

/// Lays its views out in rows, left to right, starting a new row when the next one would not fit.
struct WrapLayout: Layout {
    var spacing: CGFloat
    /// Space between rows; `spacing` when nil.
    var lineSpacing: CGFloat?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = place(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (frame, view) in zip(place(subviews, width: bounds.width), subviews) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func place(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        var frames: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        var rowStart = 0
        for view in subviews {
            // An item wider than the row gets the row's width (and wraps), never overflows it.
            let ideal = view.sizeThatFits(.unspecified)
            let size = ideal.width > width ? view.sizeThatFits(ProposedViewSize(width: width, height: nil)) : ideal
            if x > 0, x + size.width > width {
                center(&frames, from: rowStart, height: row)
                x = 0; y += row + (lineSpacing ?? spacing); row = 0; rowStart = frames.count
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing; row = max(row, size.height)
        }
        center(&frames, from: rowStart, height: row)
        return frames
    }

    /// Centres a row's views vertically on the row (words beside 28-point pop-up buttons).
    private func center(_ frames: inout [CGRect], from start: Int, height: CGFloat) {
        for i in frames.indices where i >= start { frames[i].origin.y += (height - frames[i].height) / 2 }
    }
}
