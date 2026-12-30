import HeronCore
import SwiftUI

// MARK: - Updates

/// Settings › Updates (Apple HIG boards): this version and whether it is the newest, Check Now; the
/// automatic update switches (installing needs checking) and the beta channel; the release notes.
struct UpdatesPane: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AppServices.self) private var services
    /// The release notes are open over the pane.
    @Binding var notes: Bool

    /// The status line under the version. "Up to date" only when the last check really found
    /// nothing; otherwise it says when Heron last looked.
    static func status(checking: Bool, lastCheck: Date?, foundNothing: Bool, now: Date = Date(), calendar: Calendar = .current) -> String {
        if checking { return "Checking for updates…" }
        guard let lastCheck else { return "Not checked yet." }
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
        return foundNothing ? "Up to date. Checked \(when)." : "Last checked \(when)."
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

    var body: some View {
        @Bindable var settings = settings
        let available = services.updaterAvailable
        let checks = services.automaticallyChecksForUpdates
        let installs = checks && services.automaticallyDownloadsUpdates
        PageGroup { version(available: available) }
        PageGroup("Automatic Updates") {
            Group {
                SettingsRow(title: "Check for updates", subtitle: "Once a day", first: true) {
                    SettingsSwitch(
                        title: "Check for updates",
                        isOn: Binding(
                            get: { checks },
                            set: { on in
                                let next = Self.switches(settingChecks: on, installs: services.automaticallyDownloadsUpdates)
                                services.setAutomaticChecks(next.checks)
                                if next.installs != services.automaticallyDownloadsUpdates { services.setAutomaticDownloads(next.installs) }
                            }))
                }
                // Greyed while checking is off: installing needs checking.
                SettingsRow(title: "Install updates", subtitle: "When you quit Heron") {
                    SettingsSwitch(title: "Install updates", isOn: Binding(get: { installs }, set: { services.setAutomaticDownloads($0) }))
                }
                .disabled(!checks)
                .opacity(checks ? 1 : 0.45)
                SettingsRow(title: "Get beta versions") { SettingsSwitch(title: "Get beta versions", isOn: $settings.betaUpdates) }
            }
            // Without a signing key Sparkle never starts; switches that cannot change anything stay off.
            .disabled(!available)
            .opacity(available ? 1 : 0.45)
        }
        PageGroup {
            SettingsRow(title: "What’s new in Heron", first: true) { Button("Release Notes…") { notes = true }.fixedSize() }
        }
        .sheet(isPresented: $notes) { ReleaseNotesSheet { notes = false } }
    }

    /// The green "up to date" mark, here and in About: only when the last check really found
    /// nothing and no update step (a failed check, a download) has its own line to show.
    static func upToDate(_ update: UpdateState, checking: Bool, lastCheck: Date?, foundNothing: Bool) -> Bool {
        update.statusLine == nil && !checking && foundNothing && lastCheck != nil
    }

    /// The version and where it stands, then Check Now (or the update's own step) and the waiting
    /// version's window.
    private func version(available: Bool) -> some View {
        let update = services.update
        let action = Self.action(update, checking: services.checkingForUpdates)
        return VStack(alignment: .leading, spacing: 0) {
            SettingsRow(
                title: "Heron \(services.appVersion)", subtitle: available ? Self.line(services) : "Updates are off in this build. It has no update feed.", first: true
            ) {
                HStack(spacing: 10) {
                    if update.offer != nil { Button("Update…") { services.showUpdate() } }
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
                    .buttonStyle(PaperButtonStyle(primary: action.does == .install || action.does == .restart))
                    .disabled(!available || action.does == .none)
                }
                .fixedSize()
            }
            .help("Build \(services.buildNumber)")
            if let progress = update.progress {
                ProgressView(value: progress).padding(.horizontal, 14).padding(.bottom, 10).accessibilityLabel(update.statusLine ?? "Downloading")
            }
        }
    }

    /// The update's own step, else when Heron last looked (General says the same).
    @MainActor static func line(_ services: AppServices) -> String {
        services.update.statusLine
            ?? status(checking: services.checkingForUpdates, lastCheck: services.lastUpdateCheck, foundNothing: services.lastCheckFoundNothing)
    }
}

/// The release notes over Settings › Updates.
public struct ReleaseNotesSheet: View {
    var done: () -> Void
    public init(done: @escaping () -> Void) { self.done = done }
    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("What’s New in Heron").font(Theme.display(22)).accessibilityAddTraits(.isHeader)
            WhatsNewSection()
            HStack {
                Spacer(minLength: 0)
                Button("Done", action: done).buttonStyle(PaperButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 640)
        // One button, so Escape closes the sheet as Done does.
        .onExitCommand(perform: done)
        .background(Theme.sheet)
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
