import AppKit
import HeronCore
import SwiftUI

// The AI usage panel beside the overview: one card per account with every limit it reports. The
// rules are pure (`AIText`, `AIRowModel`, `AIAccountGroup`) so tests read them without drawing.

// MARK: - Text

enum AIText {
    /// "4 accounts"; nothing without accounts.
    static func accountsLine(_ accounts: [AIAccount]) -> String {
        accounts.isEmpty ? "" : "\(accounts.count) account\(accounts.count == 1 ? "" : "s")"
    }

    /// "$12.40", "$50".
    static func money(_ value: Double) -> String {
        let cents = (value * 100).rounded()
        return cents.truncatingRemainder(dividingBy: 100) == 0 ? "$\(Int(cents / 100))" : String(format: "$%.2f", cents / 100)
    }

    static func number(_ value: Double, _ unit: AIUnit) -> String {
        switch unit {
        case .usd: return money(value)
        case .credits: return "\(Int(value.rounded())) credits"
        case .percent: return "\(Int(value.rounded()))%"
        }
    }

    /// "1.2M tokens", "277.9M tokens", "0 tokens".
    static func tokens(_ n: Int) -> String {
        let d = Double(n)
        func short(_ v: Double, _ suffix: String) -> String {
            let s = String(format: "%.1f", v)
            return (s.hasSuffix(".0") ? String(s.dropLast(2)) : s) + suffix
        }
        let text: String
        switch d {
        case ..<1000: text = "\(n)"
        case ..<1_000_000: text = short(d / 1000, "K")
        case ..<1_000_000_000: text = short(d / 1_000_000, "M")
        default: text = short(d / 1_000_000_000, "B")
        }
        return text + " tokens"
    }

    /// The value of a row drawn as text, not a bar: money against a cap ("$0 of $50"), credits,
    /// an amount ("$12.40 left", "$4.12 spent"), resets ("3 available"), tokens.
    static func value(_ v: AIMetricValue, display: AIUsageSettings.Display) -> String {
        switch v {
        case .limit(let used, let limit, let unit, _, _):
            switch unit {
            case .percent:
                return display == .left ? "\(Int(max(0, 100 - used / max(limit, 1) * 100).rounded()))% left" : "\(Int(min(100, used / max(limit, 1) * 100).rounded()))% used"
            case .usd: return "\(money(used)) of \(money(limit))"
            case .credits: return display == .left ? "\(number(max(0, limit - used), .credits)) left" : "\(number(used, .credits)) of \(Int(limit.rounded())) used"
            }
        case .amount(let x, let unit, let label): return "\(number(x, unit)) \(label)"
        case .resets(let count, _): return count == 0 ? "None available" : "\(count) available"
        case .tokens(let n): return tokens(n)
        }
    }

    /// The provider's name; with the account's own name when the provider has several.
    static func accountName(_ account: AIAccount, among accounts: [AIAccount]) -> String {
        accounts.filter { $0.provider == account.provider }.count > 1 ? "\(account.provider.name), \(account.label)" : account.provider.name
    }

    /// "Max plan".
    static func plan(_ plan: String?) -> String? {
        plan.map { $0.lowercased().hasSuffix("plan") ? $0 : "\($0) plan" }
    }

    /// A limit's name as a title: "5 hours" is "5 Hours", "Claude and GPT weekly" keeps its capitals.
    static func limitName(_ title: String) -> String {
        title.split(separator: " ").map { $0 == "and" ? String($0) : $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    /// When a limit refills, in words and local time: "Resets at 22:00", "Resets Friday at 02:00",
    /// "Resets January 14"; the time left instead with `clock` off ("Resets in 4h 12m").
    static func resets(_ at: Date?, clock: Bool, now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard let at else { return nil }
        if at <= now.addingTimeInterval(5 * 60) { return "Resets soon" }
        guard clock else { return AIDuration.text(from: now, to: at, calendar: calendar).map { "Resets in \($0)" } }
        if calendar.isDate(at, inSameDayAs: now) { return "Resets at \(self.clock(at, calendar: calendar))" }
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        guard at.timeIntervalSince(now) < 7 * 86400 else {
            f.setLocalizedDateFormatFromTemplate("MMMM d")
            return "Resets \(f.string(from: at))"
        }
        f.setLocalizedDateFormatFromTemplate("EEEE")
        return "Resets \(f.string(from: at)) at \(self.clock(at, calendar: calendar))"
    }

    /// A day of the resets strip: "Fri 27 Nov" (the order follows the locale).
    static func dayTitle(_ date: Date, calendar: Calendar = .current) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.setLocalizedDateFormatFromTemplate("EEE d MMM")
        return f.string(from: date)
    }

    /// A time of day: "06:00", or "6:00 AM" where the locale uses a 12-hour clock.
    static func clock(_ date: Date, calendar: Calendar = .current) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.setLocalizedDateFormatFromTemplate("jmm")
        return f.string(from: date)
    }

    /// When a reset runs out, in local time: "11 Dec, 06:00" (the order and clock follow the locale).
    static func resetDate(_ date: Date, calendar: Calendar = .current) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.setLocalizedDateFormatFromTemplate("d MMM jmm")
        return f.string(from: date)
    }

    static func outcome(_ o: AIUsageService.ClaimOutcome) -> String {
        switch o {
        case .done: return "Done: the limit is refilled."
        case .nothingToReset: return "Nothing to reset: this limit isn’t reached."
        case .noCredit: return "No reset left to use."
        case .unavailable(let why): return why
        case .notPermitted: return "This account may not use resets."
        case .failed(let why): return why
        }
    }
}

// MARK: - Rows

/// How a row warns: the menu bar's own rule (`AIMenuBarItem.tone`), always on in the panel.
enum AITone: Equatable {
    case normal, caution, warning
    var color: Color? {
        switch self {
        case .normal: return nil
        case .caution: return Theme.caution
        case .warning: return Theme.warning
        }
    }
}

/// One bounded limit as a bar row: the bar always fills with the share used; the text says left or
/// used; the reset column says "Out in …" (burning fast), "Resets in …" (use it or lose it) or the
/// reset countdown or clock time.
struct AIRowModel: Equatable, Identifiable {
    var id: String
    var title: String
    var used: Double
    var value: String
    var reset: String?
    var tone: AITone
    /// Where an even pace would be by now (0...1), when pace marks are on.
    var tick: Double?
    var help: String?
    /// The reset in words, and the pace when it runs out first: "Resets at 22:00".
    var sentence: String?
    /// What its bar fills with, 0...1: the share the amount says, left or used, and its pace mark.
    var fill: Double
    var fillTick: Double? { tick.map { fillsLeft ? 1 - $0 : $0 } }
    private var fillsLeft: Bool

    init?(entry: AIPriorityBoard.Entry, settings o: AIUsageSettings, now: Date = Date()) {
        let line = entry.line
        guard let used = line.used, let limit = line.limit, limit > 0, line.remainingFraction != nil else { return nil }
        id = line.id
        title = AIText.limitName(line.metric.title)
        self.used = min(1, max(0, used / limit))
        fillsLeft = o.display == .left
        fill = fillsLeft ? 1 - self.used : self.used
        value = AIMenuBarItem.valueText(line, o.display)
        let clock = o.resetFormat == .clock
        let runsOut = entry.note(now: now).flatMap { $0.hasPrefix("Out in ") ? "Runs out in \($0.dropFirst(7)) at this pace" : nil }
        sentence = [runsOut, AIText.resets(line.resetsAt, clock: clock, now: now)].compactMap { $0 }.joined(separator: ". ")
        if case .useItOrLoseIt(let at)? = entry.reason, clock, let time = AIDuration.reset(at, absolute: true, now: now) {
            reset = "Resets \(time)"
        } else {
            reset = entry.note(now: now) ?? AIDuration.reset(line.resetsAt, absolute: clock, now: now)
        }
        switch AIMenuBarItem.tone(line, o, warnRed: true, now: now) {
        case .plain: tone = .normal
        case .caution: tone = .caution
        case .warning: tone = .warning
        }
        let pace = line.pace(now: now)
        tick = o.paceMarks ? pace.map { Self.tickPosition($0) } : nil
        if let out = entry.note(now: now), out.hasPrefix("Out in"), let reset = line.resetsAt, let p = pace,
            let spare = AIDuration.text(seconds: reset.timeIntervalSince(now) - p.runway, now: now)
        {
            help = "At this pace: \(out.lowercased()), \(spare) before it resets"
        } else if o.paceMarks, let p = pace {
            help = AIPace.tooltip(p)
        }
    }

    /// The pace mark sits where an even pace would have used the limit by now: the share of the
    /// window elapsed, on the same bar of used share in either display.
    static func tickPosition(_ pace: AIPace.Reading) -> Double { min(1, max(0, pace.share)) }
}

/// The line a row stands for, with its menu: Pin or Unpin,
/// Hide, Show in menu bar.
struct AILimitMenu: View {
    var targets: [AILimitLine]
    @Environment(AppSettings.self) private var settings
    @Environment(AIUsageService.self) private var ai: AIUsageService?

    var body: some View {
        if let key = targets.first?.metric.key {
            let pinned = targets.allSatisfy { $0.account.pinned.contains(key) }
            Button(pinned ? "Unpin" : "Pin") {
                for t in targets where t.account.pinned.contains(key) == pinned { ai?.togglePin(t.account.id, key) }
            }
            Button("Hide") {
                for t in targets where !t.account.hidden.contains(key) { ai?.toggleHidden(t.account.id, key) }
            }
            Button("Show in Menu Bar") { settings.aiUsage = AIPanelActions.showingInMenuBar(targets[0].id, settings.aiUsage) }
        }
    }
}

enum AIPanelActions {
    /// "Show in menu bar": the limit joins the ones the menu bar shows, once.
    static func showingInMenuBar(_ id: String, _ settings: AIUsageSettings) -> AIUsageSettings {
        var s = settings
        if !s.menuChosen.contains(id) { s.menuChosen.append(id) }
        return s
    }

    /// Settings › AI Accounts: "Manage Accounts…".
    static var accountsRoute: SettingsRoute { .aiUsageSettings }
    /// "Add Account…": the pane with its add sheet open.
    static var addRoute: SettingsRoute { .aiUsageAdd }
    /// "Sign In Again…": the AI usage page with that account's sign-in started.
    static func signInRoute(_ account: AIAccount) -> SettingsRoute { .aiSignIn(account: account.id) }
}

/// A thin bar of the share its amount says (left or used), in the AI colour (or the warning colour), with the pace mark.
struct AIBar: View {
    var used: Double
    var color: Color
    var tick: Double?
    var height: CGFloat = 5
    var body: some View {
        GeometryReader { geo in
            // The bar keeps its height; the taller pace mark is drawn over it, never sizing it.
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: Paper.barRadius).fill(Theme.track)
                RoundedRectangle(cornerRadius: Paper.barRadius).fill(color).frame(width: geo.size.width * used)
            }
            .frame(height: geo.size.height)
            .overlay(alignment: .leading) {
                if let tick {
                    RoundedRectangle(cornerRadius: 1).fill(Theme.muted)
                        .frame(width: 2, height: 12)
                        .offset(x: min(max(0, geo.size.width * tick - 1), geo.size.width - 2))
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Column widths of the bar rows, as in the design.
enum AIRowLayout {
    static let mark: CGFloat = 22
    static let name: CGFloat = 64
    /// "100% used" whole.
    static let value: CGFloat = 70
    static let reset: CGFloat = 78
    /// "Claude A1 5 hours" in one column when providers show as names: the mark's and the name's
    /// room together, so the bar keeps its width.
    static var namedTitle: CGFloat { mark + 6 + name }

    /// Whether a row's name fits its column on one line. One that does not ("Claude and GPT
    /// weekly") goes over its bar: cut short, two limits of one plan read the same.
    static func nameFits(_ title: String, prefix: String? = nil, width: CGFloat) -> Bool {
        let name = NSMutableAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 12.5)])
        if let prefix { name.insert(NSAttributedString(string: prefix, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold)]), at: 0) }
        return name.size().width.rounded(.up) <= width
    }

    /// The reset column of one card: `reset`, or wider when a row's text needs it ("Resets in 23h
    /// 59m", "Resets Wed 10:59 PM"), so it never runs over the amount; every row of the card keeps
    /// one width, so the bars stay lined up.
    static func resetWidth(_ rows: [AIRowModel]) -> CGFloat {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        let widest = rows.compactMap(\.reset).map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return max(reset, widest.rounded(.up))
    }
}

/// A limit's amount; a click flips left / used everywhere.
private struct AILimitAmount: View {
    var row: AIRowModel
    var size: CGFloat
    @Environment(AppSettings.self) private var settings
    var body: some View {
        Button {
            settings.aiUsage.display = settings.aiUsage.display == .left ? .used : .left
        } label: {
            Text(row.value).font(Theme.number(size, weight: .semibold)).foregroundStyle(row.tone.color ?? Color.primary).lineLimit(1).fixedSize()
        }
        .buttonStyle(.plain)
        .help(settings.aiUsage.display == .left ? "Show used" : "Show left")
    }
}

/// When a limit resets; a click flips time left / time of day everywhere.
private struct AILimitReset: View {
    var text: String
    @Environment(AppSettings.self) private var settings
    var body: some View {
        Button {
            settings.aiUsage.resetFormat = settings.aiUsage.resetFormat == .clock ? .countdown : .clock
        } label: {
            Text(text).font(Theme.number(11, weight: .regular)).foregroundStyle(Theme.muted).lineLimit(1).fixedSize()
        }
        .buttonStyle(.plain)
        .help(settings.aiUsage.resetFormat == .clock ? "Show the time left" : "Show the reset time")
    }
}

/// A row of the dropdown's AI card: mark, name, bar (under a name too long for its column),
/// amount, reset.
struct AILimitRowView: View {
    var row: AIRowModel
    var targets: [AILimitLine]
    var provider: AIProvider
    var initials: String?
    /// The card's reset column (`AIRowLayout.resetWidth`).
    var resetWidth: CGFloat = AIRowLayout.reset
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let asName = settings.aiUsage.providersAs == .name
        let prefix = asName ? provider.name + (initials.map { " \($0)" } ?? "") + " " : nil
        let width = asName ? AIRowLayout.namedTitle : AIRowLayout.name
        let name = (Text(prefix ?? "").font(.system(size: 11, weight: .semibold)) + Text(row.title)).foregroundStyle(Theme.muted)
        let bar = AIBar(used: row.fill, color: row.tone.color ?? Theme.ai, tick: row.fillTick).frame(maxWidth: .infinity)
        HStack(spacing: 6) {
            if !asName {
                AIProviderBadge(provider: provider, initials: initials, size: 14).frame(width: AIRowLayout.mark, alignment: .leading)
            }
            if !AIRowLayout.nameFits(row.title, prefix: prefix, width: width) {
                VStack(alignment: .leading, spacing: 4) {
                    name.lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    bar
                }
                .padding(.vertical, 4)
            } else {
                name.lineLimit(1).truncationMode(.tail).frame(width: width, alignment: .leading)
                bar
            }
            AILimitAmount(row: row, size: 12.5).frame(width: AIRowLayout.value, alignment: .trailing)
            AILimitReset(text: row.reset ?? "").frame(width: resetWidth, alignment: .trailing)
        }
        .font(.system(size: 12.5))
        .frame(minHeight: 22)
        .contentShape(Rectangle())
        .help(row.help ?? "")
        .contextMenu { AILimitMenu(targets: targets) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(provider.name) \(row.title), \(row.value)\(row.reset.map { ", \($0)" } ?? "")")
    }
}

/// A row of the AI panel: the limit and when it resets, its amount, and its bar under them. The
/// reset goes under a name too long to share the line with.
struct AIPanelRow: View {
    var row: AIRowModel
    var targets: [AILimitLine]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ViewThatFits(in: .horizontal) {
                line(beside: true)
                VStack(alignment: .leading, spacing: 1) {
                    line(beside: false)
                    if let sentence = row.sentence { AILimitReset(text: sentence) }
                }
            }
            AIBar(used: row.fill, color: row.tone.color ?? Theme.ai, tick: row.fillTick, height: 3)
        }
        .padding(.top, 5).padding(.bottom, 7)
        .contentShape(Rectangle())
        .help(row.help ?? "")
        .contextMenu { AILimitMenu(targets: targets) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(row.title), \(row.value)\(row.sentence.map { ", \($0)" } ?? "")")
    }

    private func line(beside: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(row.title).font(.system(size: 13)).foregroundStyle(Theme.muted).lineLimit(1).fixedSize()
            if beside, let sentence = row.sentence { AILimitReset(text: sentence) }
            Spacer(minLength: 8)
            AILimitAmount(row: row, size: 13)
        }
    }
}

/// The provider's mark, with the account's initials when the provider has several accounts.
struct AIProviderBadge: View {
    var provider: AIProvider
    var initials: String?
    var size: CGFloat = 14
    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ProviderMarkView(provider, size: size)
            if let initials {
                Text(initials).font(.system(size: 7.5, weight: .heavy)).foregroundStyle(Theme.card)
                    .padding(.horizontal, 2)
                    .background(Color.primary, in: RoundedRectangle(cornerRadius: 3))
                    .fixedSize()
                    .offset(x: 5, y: 4)
            }
        }
        // The initials hang past the mark: room for them, so the name after it is not covered.
        .padding(.trailing, initials == nil ? 0 : 6)
        .accessibilityLabel(provider.name + (initials.map { " \($0)" } ?? ""))
    }
}

/// "2 running out · 1 used up", red when something is used up, critical or burning fast.
struct AIPill: View {
    var text: String
    var tint: Theme.Tint
    var body: some View {
        Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(tint.text)
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(tint.fill, in: RoundedRectangle(cornerRadius: 9))
            .lineLimit(1).fixedSize()
    }
}

/// A panel card: one account.
struct AIAccountGroup: Identifiable, Equatable {
    var provider: AIProvider
    var accounts: [AIAccount]
    /// The metrics shown, hidden ones left out.
    var metrics: [AIMetric]
    var id: String { accounts[0].id }

    /// The cards in account order.
    static func groups(accounts: [AIAccount], readings: [String: AIReading]) -> [AIAccountGroup] {
        var result: [AIAccountGroup] = []
        for a in accounts {
            let metrics = (readings[a.id]?.metrics ?? []).filter { !a.hidden.contains($0.key) }
            result.append(AIAccountGroup(provider: a.provider, accounts: [a], metrics: metrics))
        }
        return result
    }

    /// The lines a metric row stands for: the metric in each account that has it.
    func targets(_ key: String, readings: [String: AIReading]) -> [AILimitLine] {
        accounts.compactMap { a in readings[a.id]?.metrics.first { $0.key == key }.map { AILimitLine(account: a, metric: $0) } }
    }
}

// MARK: - The panel

/// The AI usage panel's content under its header (the header is `PopoverView`'s): the account
/// cards. The panel's foot is `PopoverView`'s too, with `AIRefreshButton`.
struct AIPanelView: View {
    @Environment(AIUsageService.self) private var ai: AIUsageService?

    var body: some View {
        if let ai, !ai.accounts.isEmpty { VStack(alignment: .leading, spacing: 9) { AIPanelContent() } } else { AINoAccounts() }
    }
}

/// "Next update in 4m · ⌘R" at the panel's foot: a click reads every account now.
struct AIRefreshButton: View {
    var ai: AIUsageService

    var body: some View {
        Button {
            ai.refreshAll(force: true)
        } label: {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                Text(Self.footerText(next: ai.nextRefresh, refreshing: !ai.refreshing.isEmpty, now: context.date))
                    .font(.system(size: 11)).foregroundStyle(Theme.muted).monospacedDigit()
            }
        }
        .buttonStyle(.plain)
        .keyboardShortcut("r", modifiers: .command)
        .help("Refresh every account now")
    }

    /// "Next update in 4m · ⌘R"; "Updating… · ⌘R" while a read is under way.
    static func footerText(next: Date?, refreshing: Bool, now: Date = Date()) -> String {
        if refreshing { return "Updating… · ⌘R" }
        guard let next, let left = AIDuration.text(from: now, to: next) else { return "Refresh · ⌘R" }
        return "Next update in \(left) · ⌘R"
    }
}

/// One card per account.
struct AIPanelContent: View {
    @Environment(AIUsageService.self) private var ai: AIUsageService?

    var body: some View {
        if let ai {
            ForEach(AIAccountGroup.groups(accounts: ai.accounts, readings: ai.readings)) { group in
                AIGroupCard(group: group)
            }
        }
    }
}

/// The panel with no account: what to do about it.
struct AINoAccounts: View {
    @Environment(AppServices.self) private var services
    var body: some View {
        Card(spacing: 6) {
            PanelCaption(text: "No accounts")
            Text("Add a Claude, ChatGPT, OpenCode or Antigravity account to see its plan limits here.")
                .font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            Button("Add Account…") { services.openSettings(AIPanelActions.addRoute) }
                .buttonStyle(PaperButtonStyle(primary: true))
        }
    }
}

// MARK: - Account cards

/// One account's card (or a unified provider's): its header, then each metric by kind.
struct AIGroupCard: View {
    var group: AIAccountGroup
    @Environment(AIUsageService.self) private var ai: AIUsageService?
    @Environment(AppSettings.self) private var settings
    @Environment(AppServices.self) private var services
    @Environment(\.colorScheme) private var scheme
    @State private var renaming: String?

    var body: some View {
        Card(spacing: 0) {
            header
            if let ai {
                let o = settings.aiUsage
                let rows = Self.rows(group, settings: o)
                ForEach(group.metrics) { metric in
                    if metric.id != group.metrics.first?.id { DashedRule() }
                    let targets = group.targets(metric.key, readings: ai.readings)
                    switch metric.value {
                    case .limit(_, _, .percent, _, _):
                        if let row = rows[metric.key] {
                            AIPanelRow(row: row, targets: targets)
                        }
                    case .resets(let count, _):
                        AIResetsRow(title: metric.title, count: count, account: group.accounts[0])
                    default:
                        PanelRowView(row: PanelRow(key: AIText.limitName(metric.title), value: AIText.value(metric.value, display: o.display)))
                    }
                }
            }
        }
    }

    /// The card's bar rows (percent limits), by metric key.
    static func rows(_ group: AIAccountGroup, settings o: AIUsageSettings, now: Date = Date()) -> [String: AIRowModel] {
        var rows: [String: AIRowModel] = [:]
        for metric in group.metrics {
            guard case .limit(_, _, .percent, _, _) = metric.value else { continue }
            let line = AILimitLine(account: group.accounts[0], metric: metric)
            let entry = AIPriorityBoard.Entry(line: line, reason: AIPriorityBoard.reason(line, o.boardOptions, now: now))
            rows[metric.key] = AIRowModel(entry: entry, settings: o, now: now)
        }
        return rows
    }

    private var header: some View {
        let first = group.accounts[0]
        let readings = group.accounts.compactMap { ai?.readings[$0.id] }
        let plans = Array(NSOrderedSet(array: readings.compactMap(\.plan))) as? [String] ?? []
        return HStack(spacing: 8) {
            if settings.aiUsage.providersAs == .logo {
                AIProviderBadge(provider: group.provider, initials: ai?.initials(first), size: 14)
            }
            Text(group.provider.name.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(Paper.labelTracking * 11).foregroundStyle(Theme.muted)
                .lineLimit(1).fixedSize()
            // The account's own name tells two accounts of one provider apart.
            if renaming == first.id {
                RenameField(account: first) { renaming = nil }
            } else if (ai?.accounts.filter { $0.provider == first.provider }.count ?? 0) > 1 {
                Text(first.label).font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 4)
            if ai?.signInExpired(first.id) == true, ai?.refreshing.contains(first.id) != true {
                // The one failure the person can end: its action takes the place of "failed".
                Button("Sign In Again…") { services.openSettings(AIPanelActions.signInRoute(first)) }
                    .buttonStyle(.plain).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.warning)
                    .lineLimit(1).fixedSize()
                    .help("Sign-in expired")
                    .accessibilityLabel("Sign-in expired. Sign in again to \(first.label)")
            } else if let status = Self.status(group.accounts.map { ai?.readings[$0.id] }, refreshing: group.accounts.contains { ai?.refreshing.contains($0.id) ?? false }) {
                Text(status.text).font(.system(size: 11)).foregroundStyle(status.problem ? Theme.caution : Theme.muted).lineLimit(1).fixedSize()
                    .help(readings.compactMap { $0.problem?.message }.joined(separator: "\n"))
            }
            if !plans.isEmpty {
                Text(plans.compactMap { AIText.plan($0) }.joined(separator: " · ")).font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1).fixedSize()
            }
        }
        .frame(minHeight: 18)
        .contentShape(Rectangle())
        .contextMenu {
            accountMenu(first)
            Divider()
            providerMenu
        }
    }

    /// ↻ refreshing, ⚠︎ failed (the menu and the hover say why), ◷ older than two refreshes.
    static func status(_ readings: [AIReading?], refreshing: Bool, now: Date = Date()) -> (text: String, problem: Bool)? {
        if refreshing { return ("↻ refreshing", false) }
        if readings.contains(where: { $0?.problem != nil }) { return ("⚠︎ failed", true) }
        if let stale = readings.compactMap({ $0 }).filter({ $0.isStale(now: now) }).map(\.fetchedAt).min() {
            return ("◷ \(Int(now.timeIntervalSince(stale) / 60)) min old", false)
        }
        return nil
    }

    @ViewBuilder private var providerMenu: some View {
        Button("Manage Accounts…") { services.openSettings(AIPanelActions.accountsRoute) }
        let status = group.provider.statusURL, dashboard = group.provider.dashboardURL
        if status != nil || dashboard != nil { Divider() }
        if let status { Button("Status Page") { services.openURL(status) } }
        if let dashboard { Button("Usage Dashboard") { services.openURL(dashboard) } }
    }

    @ViewBuilder private func accountMenu(_ account: AIAccount) -> some View {
        if let problem = ai?.readings[account.id]?.problem {
            Text("⚠︎ \(problem.message)")
            Divider()
        }
        Button("Refresh") { Task { await ai?.refresh(account, force: true) } }
        if ai?.signInExpired(account.id) == true {
            Button("Sign In Again…") { services.openSettings(AIPanelActions.signInRoute(account)) }
        }
        Button("Rename") { renaming = account.id }
    }

}

/// The account's name, edited where it is shown; Return keeps it, Esc leaves it.
private struct RenameField: View {
    var account: AIAccount
    var done: () -> Void
    @Environment(AIUsageService.self) private var ai: AIUsageService?
    @State private var text = ""
    @FocusState private var focused: Bool
    var body: some View {
        TextField("Name", text: $text)
            .textFieldStyle(.roundedBorder).controlSize(.small)
            .font(.system(size: 11))
            .focused($focused)
            .onAppear {
                text = account.label; focused = true
            }
            .onSubmit {
                let name = text.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty, var a = ai?.accounts.first(where: { $0.id == account.id }) { a.label = name; ai?.update(a) }
                done()
            }
            .onExitCommand { done() }
    }
}

/// "Limit resets   3 available": a row with the chart glyph, like a history row; resting on it
/// (or clicking) opens the account's resets beside the panel (`AIResetsPage`). Amber when a reset
/// runs out soon (`Warnings.isResetExpiringSoon`).
struct AIResetsRow: View {
    var title: String
    var count: Int
    var account: AIAccount
    @Environment(AIUsageService.self) private var ai: AIUsageService?

    /// What the row opens: this account's resets.
    static func item(_ account: AIAccount) -> HistoryItem {
        HistoryItem(part: .ai, source: .aiResets(account: account.id), title: "Limit resets", unit: .count, color: Theme.ai)
    }

    /// The count's colour: amber when one of the account's resets runs out soon.
    static func color(_ grants: [AIResetGrant], now: Date = Date()) -> Color {
        Warnings.isResetExpiringSoon(AIResetGrant.list(grants).compactMap(\.expiresAt).first, now: now) ? Theme.caution : .primary
    }

    var body: some View {
        // swiftlint:disable:next empty_count - `count` is the reset count, an Int
        let holds = count > 0
        PanelRowView(
            row: PanelRow(
                key: AIText.limitName(title), value: AIText.value(.resets(count: count, expiries: []), display: .left),
                valueColor: Self.color(ai?.readings[account.id]?.grants ?? []), history: holds ? Self.item(account) : nil))
    }
}
