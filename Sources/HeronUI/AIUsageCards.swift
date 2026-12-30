import HeronCore
import SwiftUI

/// The AI Usage page (Apple HIG boards): a card per account, in the accounts' order, each limit
/// with what is left as a big number, a bar and when it resets; then the limit resets of the next
/// 30 days for every account that has some. The rows are the panel's (`AIGroupCard.rows`), so a
/// limit reads the same here, in the panel, on the card and in the menu bar.
public struct AIUsagePage: View {
    /// heron-snap's way to draw every strip's readout for a moment.
    var hover: Date?
    @Environment(AIUsageService.self) private var ai: AIUsageService?
    @Environment(AIAccountActions.self) private var actions: AIAccountActions?

    /// Room under the last sheet for its strip's readout, which hangs past the sheet: without it
    /// the end of the page cuts it.
    static let readoutRoom: CGFloat = 90

    public init(hover: Date? = nil) { self.hover = hover }

    /// A strip's readout hangs over the sheet below it, so each sheet is drawn above the next.
    static func layer(_ index: Int, of count: Int) -> Double { Double(count - index) }

    public var body: some View {
        PageScroll { width in
            if let ai, !ai.accounts.isEmpty {
                GroupColumns(columns: width >= PageMetrics.sideBySide ? 2 : 1, spacing: PageMetrics.gap) {
                    ForEach(AIAccountGroup.groups(accounts: ai.accounts, readings: ai.readings)) { AIUsageAccountCard(group: $0) }
                }
                .fixedSize(horizontal: false, vertical: true)
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    let plans = ai.accounts.map { AIResetPlan.make(account: $0, reading: ai.readings[$0.id], soon: Warnings.resetSoon, now: context.date) }
                    // swiftlint:disable:next empty_count - `count` is the reset count, an Int
                    let shown = Array(zip(ai.accounts, plans)).filter { $0.1.count > 0 }
                    VStack(alignment: .leading, spacing: PageMetrics.gap) {
                        ForEach(Array(shown.enumerated()), id: \.element.0.id) { index, sheet in
                            resets(sheet.0, sheet.1, among: ai.accounts).zIndex(Self.layer(index, of: shown.count))
                        }
                    }
                    .padding(.bottom, shown.isEmpty ? 0 : Self.readoutRoom)
                }
            } else {
                PageGroup {
                    SettingsRow(title: "No accounts", subtitle: "Add a Claude, ChatGPT, OpenCode or Antigravity account to see its limits.", first: true) {
                        Button("Add Account…") { actions?.add() }.buttonStyle(PaperButtonStyle(primary: true)).fixedSize()
                    }
                }
            }
        }
    }

    /// The account's resets strip, as on its resets page. Not a `PageGroup`: that clips the readout.
    private func resets(_ account: AIAccount, _ plan: AIResetPlan, among accounts: [AIAccount]) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            GroupHeading(title: "\(AIText.accountName(account, among: accounts)) Limit Resets", note: "\(plan.count) available, next 30 days")
            VStack(alignment: .leading, spacing: 12) {
                // Always under the lines: above them it covers this sheet's title.
                AIResetStrip(plan: plan, hover: hover, room: 0).zIndex(1)
                AIResetFacts(plan: plan, size: 13)
                if let advice = plan.advice {
                    Text(advice.text).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(advice.urgent ? Theme.caution : Color.primary)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .paperSheet(Theme.settingsCard, radius: PageMetrics.cardRadius)
        }
    }
}

/// One account on the AI Usage page: its name and plan over a card, each limit a row of it.
struct AIUsageAccountCard: View {
    var group: AIAccountGroup
    @Environment(AIUsageService.self) private var ai: AIUsageService?
    @Environment(AppSettings.self) private var settings
    @Environment(AppServices.self) private var services
    @Environment(AIAccountActions.self) private var actions: AIAccountActions?

    var body: some View {
        let account = group.accounts[0]
        let reading = ai?.readings[account.id]
        let rows = AIGroupCard.rows(group, settings: settings.aiUsage)
        let limits = group.metrics.compactMap { rows[$0.key] }
        let others = group.metrics.filter { metric in
            switch metric.value {
            case .limit(_, _, .percent, _, _), .resets: return false
            default: return true
            }
        }
        PageGroup(AIText.accountName(account, among: ai?.accounts ?? []), note: AIText.plan(reading?.plan)) {
            if let problem = reading?.problem {
                SettingsRow(title: problem.message, subtitle: "The last limits Heron read are below.".unless(group.metrics.isEmpty), first: true) {
                    if let ai, ai.signInExpired(account.id) {
                        Button("Sign In Again…") { actions?.signInAgain(account, ai: ai, services: services) }.fixedSize()
                            .accessibilityLabel("Sign in again to \(account.label)")
                    }
                }
                .foregroundStyle(Theme.warning)
            } else if reading == nil {
                SettingsRow(title: ai?.refreshing.contains(account.id) == true ? "Checking…" : "Its limits show here after the first reading.", first: true) {
                    EmptyView()
                }
            }
            ForEach(Array(limits.enumerated()), id: \.element.id) { i, row in
                limit(row, targets: ai.map { group.targets(metricKey(row), readings: $0.readings) } ?? [])
                    .overlay(alignment: .top) { if i > 0 || reading?.problem != nil { DashedRule() } }
            }
            ForEach(Array(others.enumerated()), id: \.element.id) { i, metric in
                SettingsRow(title: AIText.limitName(metric.title), first: i == 0 && limits.isEmpty && reading?.problem == nil) {
                    Text(AIText.value(metric.value, display: settings.aiUsage.display)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                }
            }
        }
        .accessibilityLabel("\(account.provider.name), \(account.label)")
    }

    private func metricKey(_ row: AIRowModel) -> String { group.metrics.first { AILimitLine(account: group.accounts[0], metric: $0).id == row.id }?.key ?? "" }

    /// A limit: its name and amount, the bar of what the amount says with the pace mark, the reset.
    private func limit(_ row: AIRowModel, targets: [AILimitLine]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(row.title).font(.system(size: 13))
                Spacer(minLength: 8)
                if let color = row.tone.color { HeronIconView(.warning, size: 15).foregroundStyle(color).accessibilityHidden(true) }
                Text(row.value).font(Theme.display(16)).lineLimit(1).fixedSize()
            }
            AIPaperBar(fill: row.fill, color: row.tone.color ?? Theme.ai, tick: row.fillTick)
            if let sentence = row.sentence, !sentence.isEmpty {
                Text(sentence).font(.system(size: 11)).foregroundStyle(Theme.muted).monospacedDigit().padding(.top, 1)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .contentShape(Rectangle())
        .help(row.help ?? "")
        .contextMenu { AILimitMenu(targets: targets) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(row.title), \(row.value)\(row.sentence.map { ", \($0)" } ?? "")")
    }
}

extension String {
    /// The text, or nil when it does not apply.
    fileprivate func unless(_ condition: Bool) -> String? { condition ? nil : self }
}

/// The page's limit bar: the amount in a pressed-in well, the pace mark standing over it.
struct AIPaperBar: View {
    var fill: Double
    var color: Color
    var tick: Double?

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                PaperWell(radius: 2, fill: Theme.track)
                RoundedRectangle(cornerRadius: 2).fill(color).frame(width: geo.size.width * fill.unitClamped)
            }
            .overlay(alignment: .leading) {
                if let tick {
                    Rectangle().fill(Color.primary)
                        .frame(width: 2, height: 13)
                        .offset(x: min(max(0, geo.size.width * tick - 1), geo.size.width - 2))
                        .help("Pace")
                }
            }
        }
        .frame(height: 7)
        .accessibilityHidden(true)
    }
}
