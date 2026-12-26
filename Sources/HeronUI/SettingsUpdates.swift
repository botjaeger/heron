import HeronCore
import SwiftUI

// MARK: - Updates

/// Settings › Updates: this version and whether it is the newest, Check Now, then the automatic
/// update switches (installing needs checking) and the channel, with one line on what happens;
/// under it What's New.
struct UpdatesPane: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AppServices.self) private var services
    /// The pane's width, as laid out.
    @State private var width: CGFloat = 0

    /// The status line under the version. "Up to date" only when the last check really found
    /// nothing; otherwise it says when Heron last looked.
    static func status(checking: Bool, lastCheck: Date?, foundNothing: Bool, now: Date = Date(), calendar: Calendar = .current) -> String {
        if checking { return "Checking for updates…" }
        guard let lastCheck else { return "Not checked yet" }
        let when: String
        if now.timeIntervalSince(lastCheck) < 60 {
            when = "just now"
        } else if calendar.isDate(lastCheck, inSameDayAs: now) {
            when = "today at \(lastCheck.formatted(date: .omitted, time: .shortened))"
        } else if calendar.isDateInYesterday(lastCheck) {
            when = "yesterday at \(lastCheck.formatted(date: .omitted, time: .shortened))"
        } else {
            when = "on \(lastCheck.formatted(date: .abbreviated, time: .shortened))"
        }
        return foundNothing ? "Heron is up to date · checked \(when)" : "Last checked \(when)"
    }

    enum Does { case check, install, restart, none }

    /// The main button: Check Now with nothing waiting, Install Update for a waiting version,
    /// Restart Heron Now once it is downloaded, and a busy title while it works.
    static func action(_ update: UpdateState, checking: Bool) -> (title: String, does: Does) {
        switch update {
        case .available: ("Install Update", .install)
        case .downloading: ("Downloading…", .none)
        case .preparing: ("Preparing…", .none)
        case .ready: ("Restart Heron Now", .restart)
        case .installing: ("Installing…", .none)
        case .checking: ("Checking…", .none)
        case .idle, .failed: checking ? ("Checking…", .none) : ("Check Now", .check)
        }
    }

    /// The two switches after "Check automatically" is set: installing needs checking,
    /// so turning checks off turns installing off too.
    static func switches(settingChecks checks: Bool, installs: Bool) -> (checks: Bool, installs: Bool) { (checks, checks && installs) }

    /// The one line under the switches: what happens when an update comes out.
    static func flowHint(checks: Bool, installs: Bool) -> String {
        if !checks { return "Heron will not look for updates. Use Check Now when you want one." }
        return installs
            ? "When an update comes out, Heron installs it the next time you quit. What’s New shows what changed."
            : "When an update comes out, Heron marks its menu bar icon and asks before installing."
    }

    var body: some View {
        let available = services.updaterAvailable
        VStack(alignment: .leading, spacing: 18) {
            if !available {
                // Without a signing key Sparkle never starts; switches that cannot change anything stay off.
                Text("Updates are off in this build. It was made without an update feed and signing key.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 14) {
                version(available: available)
                DashedRule()
                automatic.disabled(!available)
            }
            .padding(.horizontal, 20).padding(.vertical, 18)
            .paperSheet(Theme.sheet)
            WhatsNewSection(narrow: narrow).id(SettingsRoute.whatsNewID)
        }
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            width = $0
        }
    }

    private var narrow: Bool { width > 0 && width < SettingsPaneView.wide }

    /// The green "up to date" mark, here and in About: only when the last check really found
    /// nothing and no update step (a failed check, a download) has its own line to show.
    static func upToDate(_ update: UpdateState, checking: Bool, lastCheck: Date?, foundNothing: Bool) -> Bool {
        update.statusLine == nil && !checking && foundNothing && lastCheck != nil
    }

    /// The version in the display face and the status line beside the mark, then Check Now (or the
    /// update's own step) and the waiting version's notes.
    private func version(available: Bool) -> some View {
        let update = services.update
        let upToDate = Self.upToDate(update, checking: services.checkingForUpdates, lastCheck: services.lastUpdateCheck, foundNothing: services.lastCheckFoundNothing)
        let action = Self.action(update, checking: services.checkingForUpdates)
        return HStack(spacing: 14) {
            HeronMark(size: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text("Heron \(services.appVersion)").font(Theme.display(22)).monospacedDigit().lineLimit(1)
                    .help("Build \(services.buildNumber)")
                HStack(spacing: 6) {
                    Circle().fill(update.offer != nil ? Theme.accent : (upToDate ? Theme.memory : Theme.muted)).frame(width: 7, height: 7).accessibilityHidden(true)
                    Text(Self.line(services))
                        .font(.system(size: 13)).foregroundStyle(Theme.muted).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                if let progress = update.progress {
                    ProgressView(value: progress).frame(maxWidth: 360).accessibilityLabel(update.statusLine ?? "Downloading")
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 10) {
                if update.offer != nil {
                    Button("Update…") { services.showUpdate() }
                }
                Button(action.title) {
                    switch action.does {
                    case .check:
                        services.checkingForUpdates = true
                        services.checkForUpdates()
                    case .install: services.installUpdate()
                    case .restart: services.restartToUpdate()
                    case .none: break
                    }
                }
                .buttonStyle(PaperButtonStyle(primary: true))
                .keyboardShortcut(.defaultAction)
                .disabled(!available || action.does == .none)
            }
            .fixedSize()
        }
    }

    /// The update's own step, else when Heron last looked (General says the same).
    @MainActor static func line(_ services: AppServices) -> String {
        services.update.statusLine
            ?? status(checking: services.checkingForUpdates, lastCheck: services.lastUpdateCheck, foundNothing: services.lastCheckFoundNothing)
    }

    /// Check, Install and Channel, side by side (one under the other in a narrow window), and what
    /// they mean together.
    private var automatic: some View {
        @Bindable var settings = settings
        let checks = services.automaticallyChecksForUpdates
        let installs = checks && services.automaticallyDownloadsUpdates
        let layout = narrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(alignment: .center, spacing: 18))
        return VStack(alignment: .leading, spacing: 12) {
            layout {
                cell("Check automatically", "Once a day. Updates are signed, so only real ones install.") {
                    SettingsSwitch(
                        title: "Check automatically",
                        isOn: Binding(
                            get: { checks },
                            set: { on in
                                let next = Self.switches(settingChecks: on, installs: services.automaticallyDownloadsUpdates)
                                services.setAutomaticChecks(next.checks)
                                if next.installs != services.automaticallyDownloadsUpdates { services.setAutomaticDownloads(next.installs) }
                            }))
                }
                DashedRule(vertical: !narrow)
                // Greyed with its reason while checking is off: installing needs checking.
                cell("Install automatically", checks ? "Downloads in the background, installs when you quit Heron." : "Needs “Check automatically”.") {
                    SettingsSwitch(title: "Install automatically", isOn: Binding(get: { installs }, set: { services.setAutomaticDownloads($0) }))
                        .disabled(!checks)
                }
                .opacity(checks ? 1 : 0.45)
                DashedRule(vertical: !narrow)
                cell("Channel", settings.betaUpdates ? "New features earlier; may have rough edges." : "Tested releases only.") {
                    SettingsSegments(title: "Channel", selection: $settings.betaUpdates, options: [(false, "Stable"), (true, "Beta")])
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Text(Self.flowHint(checks: checks, installs: installs))
                .font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func cell<Control: View>(_ title: String, _ note: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(note).font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            control().fixedSize()
        }
        .frame(maxWidth: .infinity)
    }
}

/// "Chip ........ Apple M3 Max" rows in their own card.
struct FactRow: View {
    var title: String
    var value: String
    var first = false
    var body: some View {
        SettingsRow(title: title, first: first, minHeight: 44) {
            Text(value).font(.system(size: 13)).foregroundStyle(Theme.muted).multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
        }
    }
}
