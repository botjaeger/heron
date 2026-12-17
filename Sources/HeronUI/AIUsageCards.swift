import HeronCore
import SwiftUI

/// The AI usage page's Usage side (Main mockup): a sheet per account, in the accounts' order,
/// with each limit as a bar (its pace mark where an even pace would be by now) and the note under
/// it; the account's other readings along the foot; then the limit resets of the next 30 days for
/// every account that has some. The rows are the panel's (`AIGroupCard.rows`), so a limit reads
/// the same here, in the panel, on the card and in the menu bar.
struct AIUsageCards: View {
    /// Remove… on a card: the page asks first.
    var remove: (String) -> Void
    @Environment(AIUsageService.self) private var ai: AIUsageService?
    @Environment(AppSettings.self) private var settings

    var body: some View {
        if let ai, !ai.accounts.isEmpty {
            VStack(alignment: .leading, spacing: 18) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 18, alignment: .top), GridItem(.flexible(), spacing: 18, alignment: .top)], spacing: 18) {
                    ForEach(AIAccountGroup.groups(accounts: ai.accounts, readings: ai.readings)) { group in
                        AIUsageAccountCard(group: group) { remove(group.accounts[0].id) }
                    }
                }
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    let plans = ai.accounts.map { AIResetPlan.make(account: $0, reading: ai.readings[$0.id], soon: Warnings.resetSoon, now: context.date) }
                    VStack(alignment: .leading, spacing: 18) {
                        // swiftlint:disable:next empty_count - `count` is the reset count, an Int
                        ForEach(Array(zip(ai.accounts, plans)).filter { $0.1.count > 0 }, id: \.0.id) { account, plan in
                            resets(account, plan)
                        }
                    }
                }
            }
        } else {
            Text("No accounts. Add one to see its limits.")
                .font(.system(size: 13)).foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 22).padding(.vertical, 18)
                .paperSheet(Theme.sheet)
        }
    }

    /// "Limit resets · next 30 days": the account's resets strip, as on its resets page.
    private func resets(_ account: AIAccount, _ plan: AIResetPlan) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Limit resets · next 30 days").font(Theme.display(20))
                Spacer(minLength: 8)
                Text("\(account.provider.name) · \(plan.count) available").font(.system(size: 13)).foregroundStyle(Theme.muted).monospacedDigit()
            }
            AIResetStrip(plan: plan).zIndex(1)
            if let advice = plan.advice {
                Text(advice.text).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(advice.urgent ? Theme.caution : Color.primary)
            }
        }
        .padding(.horizontal, 22).padding(.vertical, 18)
        .paperSheet(Theme.sheet)
    }
}

/// One account on the Usage side: its mark and name, the plan and Remove…, then each limit.
struct AIUsageAccountCard: View {
    var group: AIAccountGroup
    var remove: () -> Void
    @Environment(AIUsageService.self) private var ai: AIUsageService?
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let account = group.accounts[0]
        let reading = ai?.readings[account.id]
        let rows = AIGroupCard.rows(group, settings: settings.aiUsage)
        let others = group.metrics.filter { metric in
            switch metric.value {
            case .limit(_, _, .percent, _, _), .resets: return false
            default: return true
            }
        }
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                AIProviderBadge(provider: account.provider, initials: ai?.initials(account), size: 22)
                VStack(alignment: .leading, spacing: 0) {
                    Text(account.provider.name).font(Theme.display(22)).lineLimit(1).minimumScaleFactor(0.7)
                    // The plan sits with the label, so the provider's name keeps the room.
                    Text([account.label, reading?.plan].compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
                }
                .layoutPriority(1)
                Spacer(minLength: 8)
                Button(action: remove) {
                    Text("Remove…").font(.system(size: 12)).foregroundStyle(Theme.warning)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(account.label)")
            }
            if let problem = reading?.problem {
                Text(problem.message).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
            } else if reading == nil {
                Text(ai?.refreshing.contains(account.id) == true ? "Checking…" : "Its limits show here after the first reading.")
                    .font(.system(size: 13)).foregroundStyle(Theme.muted)
            }
            ForEach(group.metrics) { metric in
                if let row = rows[metric.key] { limit(row) }
            }
            if !others.isEmpty {
                HStack(alignment: .top, spacing: 18) {
                    ForEach(others) { metric in
                        VStack(alignment: .leading, spacing: 2) {
                            SettingsCaption(metric.title)
                            Text(AIText.value(metric.value, display: settings.aiUsage.display)).font(.system(size: 13, weight: .bold)).monospacedDigit()
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.top, 10)
                .overlay(alignment: .top) { DashedRule() }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 22).padding(.vertical, 18)
        .paperSheet(Theme.sheet)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(account.provider.name), \(account.label)")
    }

    /// A limit: its name and amount, the paper bar with the pace mark, the reset or pace note.
    private func limit(_ row: AIRowModel) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(row.title).font(.system(size: 14))
                Spacer(minLength: 8)
                Text(row.value).font(.system(size: 14, weight: .bold)).monospacedDigit().foregroundStyle(row.tone.color ?? Color.primary)
            }
            AIPaperBar(used: row.used, color: row.tone.color ?? Theme.ai, tick: row.tick)
            if let note = row.reset {
                Text(note).font(.system(size: 12)).foregroundStyle(Theme.muted).monospacedDigit()
            }
        }
        .help(row.help ?? "")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(row.title), \(row.value)\(row.reset.map { ", \($0)" } ?? "")")
    }
}

/// The Usage side's limit bar: the share used in a pressed-in well, the pace mark standing over it.
struct AIPaperBar: View {
    var used: Double
    var color: Color
    var tick: Double?

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                PaperWell(radius: 2)
                RoundedRectangle(cornerRadius: 2).fill(color).frame(width: geo.size.width * min(1, max(0, used)))
            }
            .overlay(alignment: .leading) {
                if let tick {
                    Rectangle().fill(Color.primary)
                        .frame(width: 2, height: 20)
                        .offset(x: min(max(0, geo.size.width * tick - 1), geo.size.width - 2))
                        .help("Pace")
                }
            }
        }
        .frame(height: 12)
        .accessibilityHidden(true)
    }
}
