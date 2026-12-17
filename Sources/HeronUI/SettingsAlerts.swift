import HeronCore
import SwiftUI

// MARK: - Alerts

/// The Alerts page (Main mockup): whether macOS lets Heron notify (only when it does not), every
/// rule with its reading now, Edit rule… and its switch; Limit repeats and the AI limit alerts
/// beside them; then Recent, the last notifications Heron sent, in local time.
struct AlertsPane: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AppServices.self) private var services
    @Environment(Monitor.self) private var monitor
    @State private var editing: AlertRule?

    var body: some View {
        @Bindable var settings = settings
        let rules = settings.alertRules
        VStack(alignment: .leading, spacing: 22) {
            PageHeading(label: "Notifications", title: "Alerts") { EmptyView() }
            if !services.notificationPermission.delivers { permissionRow }
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        SettingsCaption("Rules")
                        Spacer(minLength: 8)
                        Button("Add rule…") { editing = AlertRule.newRule }.buttonStyle(PaperButtonStyle(primary: true))
                    }
                    .padding(.bottom, 4)
                    if rules.isEmpty {
                        Text("No rules yet. Add one to get a notification when something needs you.")
                            .font(.system(size: 13)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, 12)
                    }
                    ForEach(Array(rules.enumerated()), id: \.element.id) { index, rule in
                        ruleRow(rule, last: index == rules.count - 1)
                    }
                }
                .padding(.horizontal, 22).padding(.vertical, 14)
                .paperSheet(Theme.sheet)
                .frame(maxWidth: .infinity, alignment: .top)
                .layoutPriority(1.3)
                VStack(alignment: .leading, spacing: 18) {
                    SettingsGroup("For every rule", top: 0) {
                        SettingsRow(
                            title: "Limit repeats",
                            subtitle: settings.alertCooldown ? "Each rule notifies at most once every 10 minutes" : "A rule notifies every time its condition comes true",
                            first: true, minHeight: 52
                        ) {
                            SettingsSwitch(title: "Limit repeats", isOn: $settings.alertCooldown)
                        }
                    }
                    AILimitAlerts()
                }
                .frame(maxWidth: .infinity, alignment: .top)
            }
            recent
        }
        .onAppear { services.refreshNotificationPermission() }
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
    }

    // MARK: Recent

    /// "Today 11:02", "Yesterday 17:40", "Mon 14 Dec 15:12": when a notification went out, in
    /// local time (the clock follows the locale).
    static func when(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let time = AIText.clock(date, calendar: calendar)
        if calendar.isDate(date, inSameDayAs: now) { return "Today \(time)" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return "Yesterday \(time)" }
        return "\(AIText.dayTitle(date, calendar: calendar)) \(time)"
    }

    private var recent: some View {
        let sent = settings.recentAlerts
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                SettingsCaption("Recent")
                Spacer(minLength: 8)
                if !sent.isEmpty { Button("Clear") { settings.clearRecentAlerts() } }
            }
            VStack(alignment: .leading, spacing: 0) {
                if sent.isEmpty {
                    Text("Nothing sent yet. The last \(RecentAlert.limit) notifications Heron sends show here.")
                        .font(.system(size: 13)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 12)
                }
                ForEach(Array(sent.enumerated()), id: \.offset) { index, alert in
                    HStack(alignment: .top, spacing: 16) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(alert.title).font(.system(size: 14, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                            Text(alert.body).font(.system(size: 13)).foregroundStyle(Theme.muted).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        Text(Self.when(alert.date)).font(.system(size: 13)).foregroundStyle(Theme.muted).monospacedDigit().lineLimit(1).fixedSize()
                    }
                    .padding(.vertical, 12)
                    .overlay(alignment: .bottom) { if index < sent.count - 1 { DashedRule() } }
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 22).padding(.vertical, 8)
            .paperSheet(Theme.sheet)
        }
    }

    /// "Notifications are allowed" with a dot, or what to do when they are not.
    private var permissionRow: some View {
        let permission = services.notificationPermission
        let dot: Color =
            switch permission {
            case .allowed: Theme.memory
            case .denied: Theme.warning
            case .notAsked: Theme.network
            case .unavailable: Theme.muted
            }
        return SettingsCard {
            HStack(spacing: 12) {
                Circle().fill(dot).frame(width: 8, height: 8).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(permission.title).font(.system(size: 13, weight: .medium))
                    Text(permission.hint).font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if let title = permission.actionTitle {
                    Button(title) {
                        switch permission.action {
                        case .ask?: services.requestNotifications()
                        default: services.openURL(AppServices.notificationSettings)
                        }
                    }
                    .fixedSize()
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .frame(minHeight: 52)
            .accessibilityElement(children: .contain)
        }
    }

    /// The rule as a sentence and its reading now (or why it is quiet), Edit rule… and its switch.
    private func ruleRow(_ rule: AlertRule, last: Bool) -> some View {
        let text = rule.summary(unit: settings.temperatureUnit)
        let now = AlertPreview.reading(rule.subject, in: monitor.snapshot, unit: settings.temperatureUnit)
        return HStack(spacing: 12) {
            AlertRuleTile(subject: rule.subject).opacity(rule.enabled ? 1 : 0.55)
            VStack(alignment: .leading, spacing: 2) {
                Text(Units.keepTogether(text)).font(.system(size: 14, weight: .semibold)).monospacedDigit().lineLimit(2)
                    .foregroundStyle(rule.enabled ? Color.primary : Theme.muted)
                Text(Units.keepTogether(rule.enabled ? (now.map { "Right now: \($0)" } ?? "No reading on this Mac") : "This rule is off, so Heron will not send it."))
                    .font(.system(size: 12)).foregroundStyle(Theme.muted).monospacedDigit().lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Edit rule…") { editing = rule }.font(.system(size: 12))
            SettingsSwitch(
                title: "Send “\(text)”",
                isOn: Binding(
                    get: { settings.alertRules.first { $0.id == rule.id }?.enabled ?? false },
                    set: { on in if let i = settings.alertRules.firstIndex(where: { $0.id == rule.id }) { settings.alertRules[i].enabled = on } }
                ))
        }
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) { if !last { DashedRule() } }
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture(count: 2).onEnded { editing = rule })
        .contextMenu {
            Button("Edit Rule…") { editing = rule }
            Button("Delete Rule") { settings.alertRules.removeAll { $0.id == rule.id } }
        }
    }
}

/// Alerts › "AI limits · every account": which AI limit states notify (they were on the AI usage
/// page; it now says which are on and links here).
struct AILimitAlerts: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AppServices.self) private var services

    var body: some View {
        let t = settings.aiUsage.thresholds
        let rows: [(AIUsageSettings.Alert, String, String)] = [
            (.warning, "Warning", "\(t.warning)% left or less"),
            (.critical, "Critical", "\(t.critical)% left or less"),
            (.burningFast, "Burning fast", "Would run out before it resets at this pace"),
            (.useItOrLoseIt, "Use it or lose it", "Resets within 24 h with over half left"),
        ]
        return SettingsGroup("AI limits · every account", top: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                SettingsRow(title: row.1, subtitle: row.2, first: index == 0) {
                    SettingsSwitch(
                        title: "Notify for \(row.1)",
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
