import HeronCore
import SwiftUI

/// Settings › General (Main mockup, "Settings page" boards): Look (the appearance as three small
/// popovers, the temperature unit) beside On this Mac (login, notifications, Privacy Mode, the
/// pace on a low battery); the graphs' span with the CPU's own graph under it, and their history;
/// then Heron itself: About, What's New, and Reset…, which asks first. The menu bar item has its
/// own page, and how often Heron reads is on the Overview page only.
struct GeneralPane: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AppServices.self) private var services
    @Environment(Monitor.self) private var monitor
    @Environment(\.settingsNavigate) private var navigate
    @Environment(\.settingsShowAbout) private var showAbout
    @State private var confirmReset = false
    @State private var confirmClearHistory = false
    /// The pane's width, as laid out: the first two cards go one under the other when it is narrow.
    @State private var width: CGFloat = 0

    private var narrow: Bool { width > 0 && width < SettingsPaneView.wide }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if narrow {
                look
                thisMac
            } else {
                // The same height, whichever is taller.
                HStack(alignment: .top, spacing: 14) {
                    look.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).paperSheet(Theme.sheet)
                    thisMac.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).paperSheet(Theme.sheet)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            graphs
            heron
        }
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            width = $0
        }
        .sheet(isPresented: $confirmReset) {
            PaperConfirm(
                title: "Reset all settings?", message: "Menu bar items, alerts and every other setting go back to their defaults.", action: "Reset",
                confirm: {
                    services.resetSettings(); confirmReset = false
                }, cancel: { confirmReset = false })
        }
        .sheet(isPresented: $confirmClearHistory) {
            PaperConfirm(
                title: "Clear history?", message: "Every graph starts again from now. Settings stay as they are.", action: "Clear",
                confirm: {
                    monitor.clearHistory(); confirmClearHistory = false
                }, cancel: { confirmClearHistory = false })
        }
        .onAppear { services.refreshNotificationPermission() }
    }

    // MARK: Look

    private var look: some View {
        @Bindable var settings = settings
        return SettingsGroup("Look", top: 0) {
            HStack(spacing: 10) {
                ForEach(AppSettings.Appearance.allCases, id: \.self) { choice in
                    AppearanceTile(appearance: choice, on: settings.appearance == choice, height: narrow ? 92 : 112) { settings.appearance = choice }
                }
            }
            .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 12)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Appearance")
            SettingsRow(title: "Temperature", subtitle: temperatureHint, minHeight: 52) {
                SettingsSegments(
                    title: "Temperature", selection: $settings.temperatureUnit,
                    options: [(Format.TemperatureUnit.celsius, "°C"), (.fahrenheit, "°F")])
            }
        }
    }

    /// "CPU is at 79 °C right now", in the unit picked; without a CPU reading, what the unit is for.
    private var temperatureHint: String {
        guard let celsius = SensorSummary.value(.cpu, in: monitor.snapshot) else { return "For every temperature Heron shows" }
        let unit = settings.temperatureUnit
        return "CPU is at \(Int(Format.converted(celsius, to: unit).rounded())) \(unit == .celsius ? "°C" : "°F") right now"
    }

    // MARK: On this Mac

    private var thisMac: some View {
        @Bindable var settings = settings
        let permission = services.notificationPermission
        return SettingsGroup("On this Mac", top: 0) {
            SettingsRow(
                title: "Open at login", subtitle: services.launchAtLogin ? "Heron starts with your Mac" : "Off: you start Heron yourself after each login",
                first: true, minHeight: 52
            ) {
                SettingsSwitch(title: "Open at login", isOn: Binding(get: { services.launchAtLogin }, set: { services.setLaunchAtLogin($0) }))
            }
            SettingsRow(
                title: "Notifications", subtitle: permission.delivers ? "Heat, full disks, low battery, AI limits" : permission.hint, minHeight: 52
            ) {
                if permission.delivers {
                    HStack(spacing: 6) {
                        Circle().fill(Theme.memory).frame(width: 7, height: 7).accessibilityHidden(true)
                        Text("Allowed").font(.system(size: 13, weight: .semibold))
                    }
                    .fixedSize()
                } else if let title = permission.actionTitle {
                    Button(title) {
                        if permission.action == .ask { services.requestNotifications() } else { services.openURL(AppServices.notificationSettings) }
                    }
                    .fixedSize()
                }
            }
            SettingsRow(
                title: "Privacy Mode",
                subtitle: settings.aiUsage.privacyMode
                    ? "Screen sharing, recordings and screenshots leave out Heron’s popover and windows"
                    : "Off: Heron’s popover and windows show when you share or record your screen",
                minHeight: 52
            ) {
                SettingsSwitch(title: "Privacy Mode", isOn: $settings.aiUsage.privacyMode)
            }
            SettingsRow(
                title: "Slow down on low battery",
                subtitle: settings.slowOnLowBattery ? "Reads every 5 s when on battery below 20%" : "Keeps the same pace on battery", minHeight: 52
            ) {
                SettingsSwitch(title: "Slow down on low battery", isOn: $settings.slowOnLowBattery)
            }
        }
    }

    // MARK: Graphs

    private var graphs: some View {
        @Bindable var settings = settings
        let range = settings.graphRange
        return SettingsCard {
            HStack(spacing: 12) {
                SettingsCaption("Graphs show the last")
                Spacer(minLength: 8)
                SettingsSegments(title: "Graphs show the last", selection: $settings.graphRange, options: AppSettings.GraphRange.allCases.map { ($0, $0.label) })
            }
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 8)
            if let cpu = monitor.snapshot.cpu {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("CPU").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.cpu)
                        Spacer(minLength: 8)
                        Text("\(Format.percent(cpu.total)) now · user and system").font(.system(size: 12)).foregroundStyle(Theme.muted).monospacedDigit()
                    }
                    UserSystemBars(
                        total: monitor.history.series(.cpu, seconds: range.rawValue, points: 60),
                        system: monitor.history.series(.cpuSystem, seconds: range.rawValue, points: 60),
                        user: cpu.user, systemNow: cpu.system, height: narrow ? 84 : 150, slots: 60, legend: false)
                    AxisLabels(labels: [HistoryView.ago(range), HistoryView.agoText(Double(range.rawValue) / 2), "Now"])
                }
                .padding(12)
                .background(PaperWell(radius: Paper.radius))
                .padding(.horizontal, 14).padding(.bottom, 6)
            }
            SettingsRow(title: "History", subtitle: "Graphs keep their last 24 h across restarts, updates and reinstalls", first: true, minHeight: 56) {
                Button("Clear…") { confirmClearHistory = true }.fixedSize()
            }
        }
    }

    // MARK: Heron

    private var heron: some View {
        // The buttons go under the name when they do not fit beside it: never a cut label.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                name
                Spacer(minLength: 12)
                buttons
            }
            VStack(alignment: .leading, spacing: 12) {
                name
                buttons
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .paperSheet(Theme.sheet)
    }

    private var name: some View {
        HStack(spacing: 12) {
            HeronMark(size: 38)
            VStack(alignment: .leading, spacing: 1) {
                Text("Heron \(services.appVersion)").font(Theme.display(16)).monospacedDigit()
                Text(UpdatesPane.line(services)).font(.system(size: 12)).foregroundStyle(Theme.muted).monospacedDigit()
            }
            .fixedSize()
        }
    }

    private var buttons: some View {
        HStack(spacing: 10) {
            Button("About Heron") { showAbout?() }
            Button("What’s New") { navigate?(.updates) }
            DashedRule(vertical: true).frame(height: 22)
            Button {
                confirmReset = true
            } label: {
                Text("Reset all settings…").foregroundStyle(Theme.warning)
            }
            .help("Puts every setting back to its default. Heron asks before it does.")
        }
        .fixedSize()
    }
}

/// One appearance to pick: a small popover drawn as it looks, its name, and a check when chosen.
/// System is half light, half dark.
struct AppearanceTile: View {
    var appearance: AppSettings.Appearance
    var on: Bool
    var height: CGFloat
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                art.frame(maxWidth: .infinity).frame(height: height, alignment: .top).clipped()
                HStack {
                    Text(appearance.rawValue.capitalized).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 4)
                    if on {
                        Image(systemName: "checkmark").font(.system(size: 7.5, weight: .heavy)).foregroundStyle(.white)
                            .frame(width: 15, height: 15).background(Theme.navy, in: Circle())
                    }
                }
                .padding(.horizontal, 10).frame(height: 30)
            }
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(on ? Theme.navyText : Theme.rule, lineWidth: on ? 2 : 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(Self.hint(appearance))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(appearance.rawValue.capitalized). \(Self.hint(appearance))")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    static func hint(_ appearance: AppSettings.Appearance) -> String {
        switch appearance {
        case .system: return "Follows macOS, light or dark"
        case .light: return "Always light"
        case .dark: return "Always dark"
        }
    }

    @ViewBuilder private var art: some View {
        switch appearance {
        case .light: MiniPopover(dark: false)
        case .dark: MiniPopover(dark: true)
        case .system:
            MiniPopover(dark: false).overlay {
                MiniPopover(dark: true).mask(alignment: .trailing) {
                    GeometryReader { geo in Rectangle().frame(width: geo.size.width / 2).offset(x: geo.size.width / 2) }
                }
            }
        }
    }
}

/// The popover as a small drawing in one mode, whatever mode the window is in: its header and
/// three cards, on the menu bar's ground.
private struct MiniPopover: View {
    var dark: Bool

    private func color(_ pair: (light: UInt32, dark: UInt32)) -> Color { Theme.resolved(pair, dark: dark) }

    var body: some View {
        let grounds = Theme.Palette.menuBarBackgrounds
        ZStack(alignment: .top) {
            Color(nsColor: NSColor(hex: dark ? grounds.dark[0] : grounds.light[0]))
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    HeronMark(size: 11)
                    bar(28, 5, Theme.Palette.ink)
                }
                .padding(.bottom, 1)
                card(Theme.Palette.cpu, 0.45)
                card(Theme.Palette.gpu, 0.3)
                card(Theme.Palette.memory, 0.72)
            }
            .padding(7)
            .frame(width: 94, alignment: .top)
            .background(color(Theme.Palette.stock), in: RoundedRectangle(cornerRadius: 6))
            .padding(.top, 13)
        }
        .accessibilityHidden(true)
    }

    private func bar(_ width: CGFloat, _ height: CGFloat, _ pair: (light: UInt32, dark: UInt32)) -> some View {
        Capsule().fill(color(pair)).frame(width: width, height: height)
    }

    private func card(_ pair: (light: UInt32, dark: UInt32), _ level: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                bar(18, 4, pair)
                Spacer(minLength: 0)
                bar(12, 4, Theme.Palette.ink)
            }
            bar(70, 3, Theme.Palette.track).overlay(alignment: .leading) { bar(70 * level, 3, pair) }
        }
        .padding(5)
        .background(color(Theme.Palette.sheet), in: RoundedRectangle(cornerRadius: 2))
    }
}
