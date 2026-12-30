import HeronCore
import SwiftUI

// MARK: - Alerts

/// Settings › Alerts (Apple HIG boards): whether macOS lets Heron notify (only when it does not);
/// every rule with its reading now; which AI limit states notify; Limit repeats; and Recent, the
/// last notifications Heron sent, in local time.
struct AlertsPane: View {
    /// File › Add Alert Rule…: a new rule opens over the pane.
    @Binding var addsRule: Bool
    @Environment(AppSettings.self) private var settings
    @Environment(AppServices.self) private var services
    @Environment(Monitor.self) private var monitor
    @State private var editing: AlertRule?
    /// The rule the − deletes: the last one clicked.
    @State private var selected: AlertRule.ID?
    @State private var deleting: AlertRule?

    var body: some View {
        @Bindable var settings = settings
        if !services.notificationPermission.delivers { PageGroup { NotificationRow(first: true) } }
        rules
        AILimitAlerts()
        PageGroup {
            SettingsRow(title: "Limit repeats", subtitle: "At most one notification for each rule in 10 minutes", first: true) {
                SettingsSwitch(title: "Limit repeats", isOn: $settings.alertCooldown)
            }
        }
        recent
    }

    // MARK: Rules

    private var rules: some View {
        let list = settings.alertRules
        return PageGroup("Rules") {
            if list.isEmpty {
                SettingsRow(title: "No rules", subtitle: "Add one to get a notification when something needs you.", first: true) { EmptyView() }
            }
            ForEach(Array(list.enumerated()), id: \.element.id) { i, rule in row(rule, first: i == 0) }
            AddRemoveBar(addTitle: "Add Rule…", removeTitle: "Delete Rule…", canRemove: list.contains { $0.id == selected }) {
                editing = AlertRule.newRule
            } remove: {
                deleting = list.first { $0.id == selected }
            }
        }
        .onAppear { services.refreshNotificationPermission() }
        .onChange(of: addsRule, initial: true) { _, adds in
            if adds { editing = AlertRule.newRule; addsRule = false }
        }
        .sheet(item: $editing) { rule in
            // A rule that is not saved yet has nothing to delete: the editor offers Cancel only.
            let isNew = !settings.alertRules.contains { $0.id == rule.id }
            let delete: ((AlertRule) -> Void)? = isNew ? nil : { deleted in settings.alertRules.removeAll { $0.id == deleted.id } }
            AlertRuleEditor(
                rule: rule, unit: settings.temperatureUnit,
                onSave: { saved in
                    if let i = settings.alertRules.firstIndex(where: { $0.id == saved.id }) { settings.alertRules[i] = saved } else { settings.alertRules.append(saved) }
                }, onDelete: delete)
        }
        .background {
            // A second sheet on the same view would replace the first.
            Color.clear.sheet(item: $deleting) { rule in
                PaperConfirm(
                    title: "Delete this rule?", message: AlertPreview.sentence(rule, unit: settings.temperatureUnit), action: "Delete Rule",
                    confirm: {
                        settings.alertRules.removeAll { $0.id == rule.id }; deleting = nil
                    }, cancel: { deleting = nil })
            }
        }
    }

    /// The rule as a sentence and its reading now, its checkbox and Edit….
    private func row(_ rule: AlertRule, first: Bool) -> some View {
        let text = AlertPreview.sentence(rule, unit: settings.temperatureUnit)
        let now = AlertPreview.now(rule.subject, in: monitor.snapshot, unit: settings.temperatureUnit)
        return HStack(spacing: 10) {
            PaperCheckbox(
                title: "Send “\(text)”",
                isOn: Binding(
                    get: { settings.alertRules.first { $0.id == rule.id }?.enabled ?? false },
                    set: { on in if let i = settings.alertRules.firstIndex(where: { $0.id == rule.id }) { settings.alertRules[i].enabled = on } }
                ))
            VStack(alignment: .leading, spacing: 1) {
                Text(Units.keepTogether(text)).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                Text(now.map { "\($0) now" } ?? "No reading on this Mac").font(.system(size: 11)).foregroundStyle(Theme.muted)
            }
            .monospacedDigit()
            Spacer(minLength: 8)
            Button("Edit…") { editing = rule }.fixedSize().accessibilityLabel("Edit “\(text)”")
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .frame(minHeight: 42)
        .background { if selected == rule.id { Theme.settingsSelection } }
        .overlay(alignment: .top) { if !first { DashedRule() } }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { editing = rule }
        .onTapGesture { selected = selected == rule.id ? nil : rule.id }
        .contextMenu {
            Button("Edit Rule…") { editing = rule }
            Button("Delete Rule…") { deleting = rule }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(selected == rule.id ? .isSelected : [])
        .accessibilityAction(named: "Select") { selected = rule.id }
    }

    // MARK: Recent

    /// "Today at 11:02", "Yesterday at 17:40", "Saturday at 14:02", "December 14 at 15:12": when a
    /// notification went out, in local time (the clock follows the locale).
    static func when(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let time = AIText.clock(date, calendar: calendar)
        if calendar.isDate(date, inSameDayAs: now) { return "Today at \(time)" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return "Yesterday at \(time)" }
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        // Within a week the weekday says enough.
        f.setLocalizedDateFormatFromTemplate(now.timeIntervalSince(date) < 6 * 86400 ? "EEEE" : "MMMM d")
        return "\(f.string(from: date)) at \(time)"
    }

    private var recent: some View {
        let sent = settings.recentAlerts
        return PageGroup("Recent") {
            if sent.isEmpty {
                SettingsRow(title: "Nothing sent yet", subtitle: "The last \(RecentAlert.limit) notifications show here.", first: true) { EmptyView() }
            }
            ForEach(Array(sent.enumerated()), id: \.offset) { index, alert in
                SettingsRow(title: alert.title, subtitle: alert.body, first: index == 0, minHeight: 42) {
                    Text(Self.when(alert.date)).font(.system(size: 11)).foregroundStyle(Theme.muted).monospacedDigit().lineLimit(1).fixedSize()
                }
                .accessibilityElement(children: .combine)
            }
            if !sent.isEmpty {
                HStack {
                    Spacer(minLength: 0)
                    Button("Clear Recent") { settings.clearRecentAlerts() }
                }
                .padding(.horizontal, 14).padding(.vertical, 7)
                .overlay(alignment: .top) { DashedRule() }
            }
        }
    }
}

/// Alerts › AI Limits: which states of a limit notify, for every account.
struct AILimitAlerts: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AppServices.self) private var services

    var body: some View {
        let t = settings.aiUsage.thresholds
        let rows: [(AIUsageSettings.Alert, String, String)] = [
            (.warning, "A limit is low", "\(t.warning)% left or less"),
            (.critical, "A limit is critical", "\(t.critical)% left or less"),
            (.burningFast, "A limit runs out before it resets", "At the pace of now"),
            (.useItOrLoseIt, "A limit resets with more than half left", "In the last 24 hours"),
        ]
        PageGroup("AI Limits") {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                SettingsRow(title: row.1, subtitle: row.2, first: index == 0) {
                    SettingsSwitch(
                        title: row.1,
                        isOn: Binding(
                            get: { settings.aiUsage.notify.contains(row.0) },
                            set: { on in
                                if on {
                                    settings.aiUsage.notify.insert(row.0)
                                    if services.notificationPermission == .notAsked { services.requestNotifications() }
                                } else {
                                    settings.aiUsage.notify.remove(row.0)
                                }
                            })
                    )
                }
            }
        }
    }
}
