import HeronCore
import SwiftUI

// MARK: - Updates

/// Settings › Updates: this version and whether it is the newest, Check Now, then the automatic
/// update switches (installing needs checking) and the channel, with one line on what happens.
struct UpdatesPane: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AppServices.self) private var services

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

    /// The two switches after "Check for updates automatically" is set: installing needs checking,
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
        @Bindable var settings = settings
        let available = services.updaterAvailable
        let checks = services.automaticallyChecksForUpdates
        let installs = checks && services.automaticallyDownloadsUpdates
        let update = services.update
        let upToDate = Self.upToDate(update, checking: services.checkingForUpdates, lastCheck: services.lastUpdateCheck, foundNothing: services.lastCheckFoundNothing)
        let action = Self.action(update, checking: services.checkingForUpdates)
        VStack(alignment: .leading, spacing: 18) {
            if !available {
                // Without a signing key Sparkle never starts; switches that cannot change anything stay off.
                Text("Updates are off in this build. It was made without an update feed and signing key.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    SettingsCard {
                        SettingsRow(
                            title: "Check for updates automatically",
                            subtitle: "Once a day, in the background. Updates are signed, so only real ones install.", first: true, minHeight: 52
                        ) {
                            SettingsSwitch(
                                title: "Check for updates automatically",
                                isOn: Binding(
                                    get: { checks },
                                    set: { on in
                                        let next = Self.switches(settingChecks: on, installs: services.automaticallyDownloadsUpdates)
                                        services.setAutomaticChecks(next.checks)
                                        if next.installs != services.automaticallyDownloadsUpdates { services.setAutomaticDownloads(next.installs) }
                                    }))
                        }
                        // Greyed with its reason while checking is off: installing needs checking.
                        SettingsRow(
                            title: "Install updates automatically",
                            subtitle: checks ? "Downloads in the background and installs the next time you quit Heron" : "Needs “Check for updates automatically”",
                            minHeight: 52
                        ) {
                            SettingsSwitch(title: "Install updates automatically", isOn: Binding(get: { installs }, set: { services.setAutomaticDownloads($0) }))
                                .disabled(!checks)
                        }
                        .opacity(checks ? 1 : 0.45)
                        SettingsRow(title: "Channel", subtitle: settings.betaUpdates ? "New features earlier; may have rough edges" : "Tested releases only", minHeight: 52) {
                            SettingsSegments(title: "Channel", selection: $settings.betaUpdates, options: [(false, "Stable"), (true, "Beta")])
                        }
                    }
                    .disabled(!available)
                    Text(Self.flowHint(checks: checks, installs: installs))
                        .font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 2)
                }
                .frame(maxWidth: .infinity, alignment: .top)
                .layoutPriority(1.2)
                // A column of its own width: the switches' priority squeezed it to a letter wide.
                thisMac(update: update, upToDate: upToDate, action: action, available: available)
                    .frame(width: Self.thisMacWidth, alignment: .top)
            }
            WhatsNewSection().id(SettingsRoute.whatsNewID)
        }
    }

    static let thisMacWidth: CGFloat = 230

    /// The green "up to date" mark, here and in About: only when the last check really found
    /// nothing and no update step (a failed check, a download) has its own line to show.
    static func upToDate(_ update: UpdateState, checking: Bool, lastCheck: Date?, foundNothing: Bool) -> Bool {
        update.statusLine == nil && !checking && foundNothing && lastCheck != nil
    }

    /// "THIS MAC", the version in the display face, the status line, then Check Now (or the
    /// update's own step) and the waiting version's notes.
    private func thisMac(update: UpdateState, upToDate: Bool, action: (title: String, does: Does), available: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsCaption("This Mac")
            Text("Heron \(services.appVersion)").font(Theme.display(22)).monospacedDigit()
                .help("Build \(services.buildNumber)")
            HStack(spacing: 6) {
                Circle().fill(update.offer != nil ? Theme.accent : (upToDate ? Theme.memory : Theme.muted)).frame(width: 7, height: 7).accessibilityHidden(true)
                Text(
                    update.statusLine
                        ?? Self.status(checking: services.checkingForUpdates, lastCheck: services.lastUpdateCheck, foundNothing: services.lastCheckFoundNothing)
                )
                .font(.system(size: 13)).foregroundStyle(Theme.muted).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            if let progress = update.progress {
                ProgressView(value: progress).accessibilityLabel(update.statusLine ?? "Downloading")
            }
            // Wrapped, never elided ("Install U…") in the narrow column.
            WrapLayout(spacing: 8) {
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
                .fixedSize()
                .keyboardShortcut(.defaultAction)
                .disabled(!available || action.does == .none)
                if update.offer != nil {
                    Button("Update…") { services.showUpdate() }.fixedSize()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 22).padding(.vertical, 18)
        .paperSheet(Theme.sheet)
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
