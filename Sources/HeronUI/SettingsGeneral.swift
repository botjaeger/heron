import HeronCore
import SwiftUI

/// Settings › General (Apple HIG boards): how Heron runs on this Mac, how its readings show, and
/// what it asks before doing: the notification permission, the graphs' history, every setting back
/// to its default.
struct GeneralPane: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AppServices.self) private var services
    @Environment(Monitor.self) private var monitor
    @State private var confirmReset = false
    @State private var confirmClearHistory = false

    var body: some View {
        @Bindable var settings = settings
        PageGroup {
            SettingsRow(title: "Open at login", first: true) {
                SettingsSwitch(title: "Open at login", isOn: Binding(get: { services.launchAtLogin }, set: { services.setLaunchAtLogin($0) }))
            }
            SettingsRow(title: "Slow down on low battery", subtitle: "Reads every 5 seconds below 20%") {
                SettingsSwitch(title: "Slow down on low battery", isOn: $settings.slowOnLowBattery)
            }
            SettingsRow(title: "Privacy Mode", subtitle: "Hides Heron when you share or record the screen") {
                SettingsSwitch(title: "Privacy Mode", isOn: $settings.aiUsage.privacyMode)
            }
        }
        PageGroup("Readings") {
            SettingsRow(title: "Update every", first: true) {
                PaperPopUp(title: "Update every", selection: $settings.interval, options: AppSettings.intervals.map { ($0, AppSettings.intervalLabel($0)) })
            }
            SettingsRow(title: "Temperature") {
                PaperPopUp(
                    title: "Temperature", selection: $settings.temperatureUnit, options: [(Format.TemperatureUnit.celsius, "Celsius"), (.fahrenheit, "Fahrenheit")])
            }
            SettingsRow(title: "Graphs show the last") {
                PaperPopUp(title: "Graphs show the last", selection: $settings.graphRange, options: AppSettings.GraphRange.allCases.map { ($0, $0.name) })
            }
            SettingsRow(title: "Appearance") {
                PaperPopUp(title: "Appearance", selection: $settings.appearance, options: AppSettings.Appearance.allCases.map { ($0, $0.rawValue.capitalized) })
            }
        }
        PageGroup {
            NotificationRow(first: true)
            SettingsRow(title: "Graph history", subtitle: "Heron keeps the last 24 hours") {
                Button("Clear History…") { confirmClearHistory = true }.fixedSize()
            }
            SettingsRow(title: "All settings") {
                Button("Reset All Settings…") { confirmReset = true }.buttonStyle(PaperButtonStyle(destructive: true)).fixedSize()
            }
        }
        .sheet(isPresented: $confirmReset) {
            PaperConfirm(
                title: "Reset all settings?", message: "Menu bar items, alerts and every other setting go back to their defaults.", action: "Reset All Settings",
                confirm: {
                    services.resetSettings(); confirmReset = false
                }, cancel: { confirmReset = false })
        }
        .background {
            // A second sheet on the same view would replace the first.
            Color.clear.sheet(isPresented: $confirmClearHistory) {
                PaperConfirm(
                    title: "Clear graph history?", message: "Every graph starts again from now. Settings stay as they are.", action: "Clear History",
                    confirm: {
                        monitor.clearHistory(); confirmClearHistory = false
                    }, cancel: { confirmClearHistory = false })
            }
        }
    }
}

/// Whether macOS lets Heron notify, with the button that changes it: in General, and in Alerts
/// while nothing gets through.
struct NotificationRow: View {
    var first = false
    @Environment(AppServices.self) private var services

    var body: some View {
        let permission = services.notificationPermission
        SettingsRow(title: "Notifications", subtitle: permission.delivers ? "Allowed" : permission.hint, first: first) {
            switch permission.action {
            case .ask?: Button("Allow Notifications…") { services.requestNotifications() }.fixedSize()
            case .openSettings?: Button("Open Notification Settings…") { services.openURL(AppServices.notificationSettings) }.fixedSize()
            case nil: EmptyView()
            }
        }
        .onAppear { services.refreshNotificationPermission() }
    }
}
