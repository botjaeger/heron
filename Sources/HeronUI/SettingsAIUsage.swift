import AppKit
import HeronCore
import SwiftUI

// Settings › AI Accounts (Apple HIG boards): the accounts and their sheets, how limits show, the
// dropdown card, the global shortcut and the command line.

// MARK: - Environment

private struct AICLIPresenceKey: EnvironmentKey { static let defaultValue: AICLIPresence = .live }

/// Whether Claude Code and the Codex CLI have a sign-in on this Mac, and the Antigravity CLI is
/// installed (the "Use … sign-in" buttons).
public struct AICLIPresence: Equatable, Sendable {
    public var claudeCode: Bool
    public var codex: Bool
    public var antigravity: Bool
    public init(claudeCode: Bool, codex: Bool, antigravity: Bool = false) {
        self.claudeCode = claudeCode; self.codex = codex; self.antigravity = antigravity
    }
    public static var live: AICLIPresence {
        AICLIPresence(claudeCode: BorrowedSignIn.hasClaudeCode, codex: BorrowedSignIn.hasCodex, antigravity: AntigravityCLI.isInstalled)
    }
}

extension EnvironmentValues {
    /// Injected by heron-snap and the tests; the app reads the files.
    public var aiCLIPresence: AICLIPresence {
        get { self[AICLIPresenceKey.self] }
        set { self[AICLIPresenceKey.self] = newValue }
    }
}

// MARK: - Shortcut

/// The global shortcut, stored as its symbols ("⌥⌘U") in `AIUsageSettings.shortcut`. Key codes are
/// the ANSI layout's (Carbon `kVK_ANSI_*`), which `RegisterEventHotKey` takes.
public struct AIShortcut: Equatable, Sendable {
    public var keyCode: UInt16
    /// ⌃ ⌥ ⇧ ⌘ only.
    public var control = false, option = false, shift = false, command = false

    static let keys: [(UInt16, String)] = [
        (0, "A"), (11, "B"), (8, "C"), (2, "D"), (14, "E"), (3, "F"), (5, "G"), (4, "H"), (34, "I"), (38, "J"), (40, "K"), (37, "L"),
        (46, "M"), (45, "N"), (31, "O"), (35, "P"), (12, "Q"), (15, "R"), (1, "S"), (17, "T"), (32, "U"), (9, "V"), (13, "W"), (7, "X"),
        (16, "Y"), (6, "Z"), (29, "0"), (18, "1"), (19, "2"), (20, "3"), (21, "4"), (23, "5"), (22, "6"), (26, "7"), (28, "8"), (25, "9"),
        (27, "-"), (24, "="), (33, "["), (30, "]"), (41, ";"), (39, "'"), (43, ","), (47, "."), (44, "/"), (42, "\\"), (50, "`"),
        (49, "Space"), (122, "F1"), (120, "F2"), (99, "F3"), (118, "F4"), (96, "F5"), (97, "F6"), (98, "F7"), (100, "F8"),
        (101, "F9"), (109, "F10"), (103, "F11"), (111, "F12"),
    ]

    public init(keyCode: UInt16, control: Bool = false, option: Bool = false, shift: Bool = false, command: Bool = false) {
        self.keyCode = keyCode; self.control = control; self.option = option; self.shift = shift; self.command = command
    }

    /// "⌥⌘U" back to a shortcut; nil for anything Heron cannot register.
    public init?(string: String) {
        var rest = Substring(string)
        var c = false, o = false, s = false, m = false
        while let first = rest.first, "⌃⌥⇧⌘".contains(first) {
            switch first {
            case "⌃": c = true
            case "⌥": o = true
            case "⇧": s = true
            default: m = true
            }
            rest = rest.dropFirst()
        }
        guard let code = Self.keys.first(where: { $0.1 == String(rest) })?.0 else { return nil }
        self.init(keyCode: code, control: c, option: o, shift: s, command: m)
        guard isValid else { return nil }
    }

    /// A key typed in the recorder; nil without ⌘, ⌃ or ⌥ (a bare key would steal typing everywhere).
    public init?(keyCode: UInt16, flags: NSEvent.ModifierFlags) {
        guard Self.keys.contains(where: { $0.0 == keyCode }) else { return nil }
        self.init(
            keyCode: keyCode, control: flags.contains(.control), option: flags.contains(.option),
            shift: flags.contains(.shift), command: flags.contains(.command))
        guard isValid else { return nil }
    }

    public var isValid: Bool { command || control || option }

    public var string: String {
        (control ? "⌃" : "") + (option ? "⌥" : "") + (shift ? "⇧" : "") + (command ? "⌘" : "") + (Self.keys.first { $0.0 == keyCode }?.1 ?? "?")
    }

    /// Carbon's modifier bits: cmdKey 0x100, shiftKey 0x200, optionKey 0x800, controlKey 0x1000.
    public var carbonModifiers: UInt32 {
        (command ? 0x100 : 0) | (shift ? 0x200 : 0) | (option ? 0x800 : 0) | (control ? 0x1000 : 0)
    }
}

// MARK: - Pane

/// Settings › AI Accounts.
struct AIAccountsPane: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AppServices.self) private var services
    @Environment(AIUsageService.self) private var ai: AIUsageService?
    @Environment(AIAccountActions.self) private var actions: AIAccountActions?
    /// The account the − removes: the last one clicked.
    @State private var selected: String?
    @State private var dragging: String?
    @State private var over: String?

    var body: some View {
        accounts
        limits
        AICardOptions()
        AIToolsGroup()
    }

    // MARK: Accounts

    /// The sign-ins to offer: only of a CLI signed in on this Mac, and not once its sign-in is added.
    static func borrowable(_ cli: AICLIPresence, accounts: [AIAccount]) -> [AIProvider] {
        var out: [AIProvider] = []
        if cli.claudeCode, !accounts.contains(where: { $0.extras["identity"] == "borrowed:claude" }) { out.append(.claude) }
        if cli.codex, !accounts.contains(where: { $0.extras["identity"] == "borrowed:codex" }) { out.append(.codex) }
        if cli.antigravity, !accounts.contains(where: { $0.extras["identity"] == "borrowed:antigravity" }) { out.append(.antigravity) }
        return out
    }

    /// Every surface lists the accounts in this order (the overview card, the menu bar, the panel);
    /// drag a row to move it.
    private var accounts: some View {
        let list = ai?.accounts ?? []
        return PageGroup("Accounts") {
            if list.isEmpty {
                SettingsRow(title: "No accounts", subtitle: "Add one to see its limits.", first: true) { EmptyView() }
            }
            ForEach(Array(list.enumerated()), id: \.element.id) { index, account in row(account, among: list, first: index == 0) }
            AddRemoveBar(addTitle: "Add Account…", removeTitle: "Remove Account…", canRemove: list.contains { $0.id == selected }) {
                actions?.add()
            } remove: {
                actions?.removing = list.first { $0.id == selected }
            }
        }
        .dragReorderList(dragging: $dragging, over: $over)
    }

    /// The tool whose sign-in is borrowed.
    static func cliName(_ p: AIProvider) -> String {
        switch p {
        case .claude: return "Claude Code"
        case .codex: return "Codex"
        case .opencode, .antigravity: return p.name
        }
    }

    /// The new place of `from` when dropped on `to`'s row, as `AIUsageService.move` takes it.
    static func moveTarget(_ ids: [String], from: String, onto to: String) -> (from: IndexSet, to: Int)? {
        guard let i = ids.firstIndex(of: from), let j = ids.firstIndex(of: to), i != j else { return nil }
        return (IndexSet(integer: i), j > i ? j + 1 : j)
    }

    private func row(_ account: AIAccount, among list: [AIAccount], first: Bool) -> some View {
        let status = Self.status(ai?.readings[account.id], refreshing: ai?.refreshing.contains(account.id) ?? false)
        let ids = list.map(\.id)
        return HStack(spacing: 10) {
            if list.count > 1 { GripDots() }
            VStack(alignment: .leading, spacing: 1) {
                // A long name (an email) is shortened in the middle, never broken across lines.
                Text(AIText.accountName(account, among: list)).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                Text(status.map { "\(Self.signedIn(account)). \($0.text)" } ?? Self.signedIn(account)).font(.system(size: 11))
                    .foregroundStyle(status?.problem == true ? Theme.warning : Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if let ai, ai.signInExpired(account.id) {
                Button("Sign In Again…") { actions?.signInAgain(account, ai: ai, services: services) }.fixedSize()
                    .accessibilityLabel("Sign in again to \(account.label)")
            }
            Button("Options…") { actions?.sheetAccount = .init(id: account.id) }.fixedSize()
                .accessibilityLabel("Options of \(account.provider.name), \(account.label)")
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .frame(minHeight: 42)
        .background { if selected == account.id { Theme.settingsSelection } }
        .overlay(alignment: .top) { if !first { DashedRule() } }
        .contentShape(Rectangle())
        .onTapGesture { selected = selected == account.id ? nil : account.id }
        .dragReorder(account.id, payload: account.id, dragging: $dragging, over: $over) { from, to in
            if let m = Self.moveTarget(ids, from: from, onto: to) { ai?.move(from: m.from, to: m.to) }
        }
        .contextMenu {
            Button("Move Up") { step(account.id, ids, by: -1) }.disabled(first)
            Button("Move Down") { step(account.id, ids, by: 1) }.disabled(ids.last == account.id)
            Divider()
            Button("Remove Account…") { actions?.removing = account }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(selected == account.id ? .isSelected : [])
        .accessibilityAction(named: "Select") { selected = account.id }
        .accessibilityAction(named: "Move up") { step(account.id, ids, by: -1) }
        .accessibilityAction(named: "Move down") { step(account.id, ids, by: 1) }
    }

    private func step(_ id: String, _ ids: [String], by offset: Int) {
        guard let i = ids.firstIndex(of: id), ids.indices.contains(i + offset), let m = Self.moveTarget(ids, from: id, onto: ids[i + offset]) else { return }
        ai?.move(from: m.from, to: m.to)
    }

    /// "Signed in with Claude Code", "Signed in with Heron", "Read from the agy command".
    static func signedIn(_ a: AIAccount) -> String {
        switch (a.signIn, a.provider) {
        case (.borrowed, .antigravity): return "Read from the agy command"
        case (.borrowed, _): return "Signed in with \(cliName(a.provider))"
        case (.oauth, _): return "Signed in with Heron"
        }
    }

    /// What the row adds: the problem, or that no answer came yet; nothing once it reads well.
    static func status(_ r: AIReading?, refreshing: Bool) -> (text: String, problem: Bool)? {
        if let p = r?.problem { return (p.message, true) }
        return r == nil ? (refreshing ? "Checking…" : "Not read yet", false) : nil
    }

    // MARK: Limits

    static func settingWarning(_ t: AIThresholds, to w: Int) -> AIThresholds { AIThresholds(warning: w, critical: t.critical) }
    static func settingCritical(_ t: AIThresholds, to c: Int) -> AIThresholds { AIThresholds(warning: t.warning, critical: c) }

    /// The amounts Low at offers, and Critical at, which stays under it.
    static let lowChoices = Array(stride(from: AIThresholds.warningRange.lowerBound, through: AIThresholds.warningRange.upperBound, by: 5))
    static func criticalChoices(_ t: AIThresholds) -> [Int] {
        Array(stride(from: AIThresholds.criticalRange.lowerBound, through: min(AIThresholds.criticalRange.upperBound, t.warning - 5), by: 5))
    }

    private var limits: some View {
        @Bindable var settings = settings
        let t = settings.aiUsage.thresholds
        return PageGroup("Limits") {
            SettingsRow(title: "Show usage as", first: true) {
                PaperPopUp(title: "Show usage as", selection: $settings.aiUsage.display, options: [(.left, "Amount Left"), (.used, "Amount Used")])
            }
            SettingsRow(title: "Reset times") {
                PaperPopUp(title: "Reset times", selection: $settings.aiUsage.resetFormat, options: [(.clock, "Time of Day"), (.countdown, "Time Left")])
            }
            SettingsRow(title: "Providers") {
                PaperPopUp(title: "Providers", selection: $settings.aiUsage.providersAs, options: [(.logo, "Logo"), (.name, "Name")])
            }
            SettingsRow(title: "Pace marks", subtitle: "Where an even pace would be by now") {
                SettingsSwitch(title: "Pace marks", isOn: $settings.aiUsage.paceMarks)
            }
            SettingsRow(title: "Low at") {
                PaperPopUp(
                    title: "Low at", selection: Binding(get: { t.warning }, set: { settings.aiUsage.thresholds = Self.settingWarning(t, to: $0) }),
                    options: Self.choices(Self.lowChoices, with: t.warning))
            }
            SettingsRow(title: "Critical at") {
                PaperPopUp(
                    title: "Critical at", selection: Binding(get: { t.critical }, set: { settings.aiUsage.thresholds = Self.settingCritical(t, to: $0) }),
                    options: Self.choices(Self.criticalChoices(t), with: t.critical))
            }
        }
    }

    /// "30% left"; a stored amount between the steps is offered too, so the pop-up is never empty.
    private static func choices(_ amounts: [Int], with stored: Int) -> [(Int, String)] {
        Set(amounts + [stored]).sorted().map { ($0, "\($0)% left") }
    }

    // MARK: Tools

    /// The command that prints the readings: the installed app's own binary, quoted when its path has spaces.
    static func command(executable: String) -> String {
        (executable.contains(" ") ? "'\(executable)'" : executable) + " usage --json"
    }

    static var executable: String {
        Bundle.main.bundleURL.pathExtension == "app"
            ? (Bundle.main.executablePath ?? "/Applications/Heron.app/Contents/MacOS/Heron")
            : "/Applications/Heron.app/Contents/MacOS/Heron"
    }
}

/// "Shortcuts and Tools": the shortcut that opens the AI panel, and the command line.
struct AIToolsGroup: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        let command = AIAccountsPane.command(executable: AIAccountsPane.executable)
        PageGroup("Shortcuts and Tools") {
            SettingsRow(title: "Open AI Usage from any app", first: true) { AIShortcutRecorder(shortcut: $settings.aiUsage.shortcut).fixedSize() }
            SettingsRow(title: "Command line", subtitle: "Heron usage --json") {
                Button("Copy Command") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(command, forType: .string)
                }
                .fixedSize()
                .help(command)
            }
        }
    }
}

extension AIAccount {
    /// What removing the account does: a borrowed sign-in stays with its CLI.
    public var removeNote: String {
        signIn == .borrowed ? "Heron stops reading it. The CLI stays signed in." : "Heron forgets this sign-in and its settings."
    }
}

/// A provider's mark (or name) with the account's initials when its provider has several.
struct AIAccountMark: View {
    var account: AIAccount
    var initials: String?
    var size: CGFloat
    var asName = false

    var body: some View {
        HStack(spacing: 4) {
            if asName {
                Text(account.provider.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.muted)
                    .frame(width: 66, alignment: .leading)
            } else {
                ZStack(alignment: .bottomTrailing) {
                    ProviderMarkView(account.provider, size: size)
                    if let initials {
                        Text(initials).font(.system(size: 7.5, weight: .heavy)).foregroundStyle(Theme.settingsCard)
                            .padding(.horizontal, 2)
                            .background(Color.primary, in: RoundedRectangle(cornerRadius: 3))
                            .offset(x: 5, y: 4)
                            .accessibilityHidden(true)
                    }
                }
            }
        }
    }
}

// MARK: - Shortcut recorder

/// "Record Shortcut", then the next key combination typed; Esc cancels, Delete clears.
struct AIShortcutRecorder: View {
    @Binding var shortcut: String?
    @State private var recording = false
    @State private var monitor: Any?
    @State private var refused = false

    var body: some View {
        HStack(spacing: 6) {
            Button {
                recording ? stop() : start()
            } label: {
                Text(recording ? (refused ? "Add ⌘, ⌃ or ⌥" : "Type a Shortcut…") : (shortcut ?? "Record Shortcut")).monospacedDigit()
            }
            .accessibilityLabel(shortcut.map { "Shortcut \($0). Record another" } ?? "Record Shortcut")
            if shortcut != nil, !recording {
                Button("Clear") { shortcut = nil }
            }
        }
        .onDisappear { stop() }
    }

    private func start() {
        refused = false
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            switch event.keyCode {
            case 53: stop()  // Esc
            case 51, 117: shortcut = nil; stop()  // Delete, Forward Delete
            default:
                if let s = AIShortcut(keyCode: event.keyCode, flags: event.modifierFlags) { shortcut = s.string; stop() } else { refused = true }
            }
            return nil
        }
    }

    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

// MARK: - Account sheet

/// One account: rename, its limits (show, pin), Refresh, Sign in again…, Remove account….
public struct AIAccountSheet: View {
    var accountID: String
    var flow: AISignInFlow
    var close: () -> Void
    @Environment(AIUsageService.self) private var ai
    @Environment(AppSettings.self) private var settings
    @State private var name = ""
    @State private var confirmRemove = false
    @State private var signingIn = false
    @State private var dragging: String?
    @State private var over: String?

    public init(accountID: String, flow: AISignInFlow, close: @escaping () -> Void) {
        self.accountID = accountID; self.flow = flow; self.close = close
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let account = ai.accounts.first(where: { $0.id == accountID }) {
                if signingIn, flow.step != .idle {
                    AISignInStepView(
                        step: flow.step, flow: flow, retry: { signInAgain(account) },
                        done: {
                            signingIn = false; flow.cancel()
                        })
                } else {
                    content(account)
                }
            } else {
                Text("This account was removed.").font(.system(size: 13)).foregroundStyle(Theme.muted)
                HStack {
                    Spacer(); Button("Done", action: close).keyboardShortcut(.defaultAction)
                }.padding(.top, 12)
            }
        }
        .buttonStyle(PaperButtonStyle())
        .padding(18)
        .frame(width: 380)
        .onAppear { name = ai.accounts.first { $0.id == accountID }?.label ?? "" }
    }

    @ViewBuilder private func content(_ account: AIAccount) -> some View {
        let reading = ai.readings[account.id]
        Text("Account").font(.system(size: 13, weight: .bold)).padding(.bottom, 10)
        HStack(spacing: 10) {
            AIAccountMark(account: account, initials: ai.initials(account), size: 22)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    TextField("Name", text: $name)
                        .textFieldStyle(.plain).font(.system(size: 15, weight: .bold))
                        .onSubmit { rename(account) }
                        .accessibilityLabel("Account name")
                    Text("✎").font(.system(size: 11)).foregroundStyle(Theme.muted).accessibilityHidden(true)
                }
                Text(([account.provider.name] + [reading?.plan].compactMap { $0 } + [AIAccountsPane.signInWord(account)]).joined(separator: " · "))
                    .font(.system(size: 11)).foregroundStyle(Theme.muted)
            }
        }
        if let problem = reading?.problem {
            Text(problem.message).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.warning).padding(.top, 8)
        }
        SettingsCaption("Limits · show, pin, drag").padding(.top, 14).padding(.bottom, 4)
        let metrics = reading?.metrics ?? []
        if metrics.isEmpty {
            Text("Its limits show here after the first reading.").font(.system(size: 12)).foregroundStyle(Theme.muted).padding(.vertical, 6)
        }
        ForEach(Array(metrics.enumerated()), id: \.element.id) { index, metric in
            HStack(spacing: 10) {
                GripDots()
                Text(metric.title).font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
                let pinned = account.pinned.contains(metric.key)
                // Only a limit with a bar can be pinned (counts, tokens and uncapped money never rank).
                if case .limit = metric.value {
                    Button {
                        ai.togglePin(account.id, metric.key)
                    } label: {
                        HeronIconView(.pin, size: 12, weight: 2).foregroundStyle(pinned ? Theme.ai : Theme.muted)
                            .frame(width: 20, height: 20).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(pinned ? "Unpin \(metric.title)" : "Pin \(metric.title)")
                    .help(pinned ? "Pinned first on the AI usage card and in the menu bar" : "Pin first on the AI usage card and in the menu bar")
                } else {
                    Color.clear.frame(width: 20, height: 20).accessibilityHidden(true)
                }
                SettingsSwitch(
                    title: "Show \(metric.title)",
                    isOn: Binding(
                        get: { !(ai.accounts.first { $0.id == account.id }?.hidden.contains(metric.key) ?? false) },
                        set: { _ in ai.toggleHidden(account.id, metric.key) }))
            }
            .padding(.vertical, 5)
            .overlay(alignment: .top) { DashedRule() }
            // Drag a limit onto another to put it there; every surface follows (`AIUsageService.moveMetric`).
            .dragReorder(metric.key, payload: metric.key, dragging: $dragging, over: $over) { from, to in
                let keys = metrics.map(\.key)
                ai.moveMetric(account.id, from, before: Self.before(keys, moving: from, onto: to))
            }
            .accessibilityAction(named: "Move up") {
                if index > 0 { ai.moveMetric(account.id, metric.key, before: metrics[index - 1].key) }
            }
            .accessibilityAction(named: "Move down") {
                if index + 2 < metrics.count {
                    ai.moveMetric(account.id, metric.key, before: metrics[index + 2].key)
                } else if index + 1 < metrics.count {
                    ai.moveMetric(account.id, metric.key, before: nil)
                }
            }
        }
        HStack(spacing: 6) {
            Button(ai.refreshing.contains(account.id) ? "Refreshing…" : "Refresh") { Task { await ai.refresh(account, force: true) } }
                .disabled(ai.refreshing.contains(account.id))
            if ai.signInExpired(account.id) { Button("Sign In Again…") { signInAgain(account) } }
            Button("Remove Account…", role: .destructive) { confirmRemove = true }.foregroundStyle(Theme.warning)
            Spacer(minLength: 0)
        }
        .padding(.top, 12)
        HStack {
            Spacer()
            Button("Done") {
                rename(account); close()
            }.keyboardShortcut(.defaultAction)
        }.padding(.top, 14)
            .sheet(isPresented: $confirmRemove) {
                PaperConfirm(
                    title: "Remove \(account.provider.name)?", message: "\(account.label): \(account.removeNote)", action: "Remove Account",
                    confirm: {
                        confirmRemove = false
                        settings.aiUsage = settings.aiUsage.forgetting(account: account.id)
                        ai.remove(account.id); close()
                    }, cancel: { confirmRemove = false })
            }
    }

    /// The key `moving` goes before when dropped on `target`'s row: it takes `target`'s place, so
    /// dragged down it lands after it (nil: at the end).
    static func before(_ keys: [String], moving: String, onto target: String) -> String? {
        let moved = OverviewArrange.move(keys, moving, onto: target)
        guard let i = moved.firstIndex(of: moving) else { return target }
        return i + 1 < moved.count ? moved[i + 1] : nil
    }

    /// The account keeps its name, place and settings (`AIUsageService.renewSignIn`).
    private func signInAgain(_ account: AIAccount) {
        signingIn = true
        flow.renew(account)
    }

    private func rename(_ account: AIAccount) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != account.label else { name = account.label; return }
        var a = account; a.label = trimmed; ai.update(a)
    }
}

/// The moment before a renewal's first step.
struct AISignInStartingView: View {
    var account: AIAccount
    var cancel: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("\(account.provider.name) · sign in again").font(.system(size: 13, weight: .bold))
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Starting the sign-in…").font(.system(size: 12)).foregroundStyle(Theme.muted)
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
            }
        }
    }
}

extension AIAccountsPane {
    /// "browser sign-in", "device code", "Claude Code’s sign-in".
    static func signInWord(_ a: AIAccount) -> String {
        switch (a.signIn, a.provider) {
        case (.borrowed, _): return "\(cliName(a.provider))’s sign-in"
        case (.oauth, .opencode): return "device code"
        case (.oauth, _): return "browser sign-in"
        }
    }
}

// MARK: - Add account sheet

/// Pick a provider, then follow its sign-in (`AISignInFlow.step`).
public struct AIAddAccountSheet: View {
    var flow: AISignInFlow
    var close: () -> Void
    @State private var provider: AIProvider = .claude
    /// The CLI whose sign-in is being borrowed ("Try Again" borrows again).
    @State private var borrowed: AIProvider?
    @Environment(AIUsageService.self) private var ai: AIUsageService?
    @Environment(\.aiCLIPresence) private var cli

    public init(flow: AISignInFlow, close: @escaping () -> Void) {
        self.flow = flow; self.close = close
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if flow.step == .idle {
                AIProviderPicker(borrowable: AIAccountsPane.borrowable(cli, accounts: ai?.accounts ?? [])) { p in
                    borrowed = nil; provider = p; flow.start(p)
                } borrow: { p in
                    borrowed = p; flow.borrow(p)
                }
                HStack {
                    Spacer(); Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                }.padding(.top, 14)
            } else {
                AISignInStepView(
                    step: flow.step, flow: flow,
                    retry: {
                        if let borrowed { flow.borrow(borrowed) } else { flow.start(provider) }
                    },
                    done: {
                        flow.cancel(); close()
                    })
            }
        }
        .buttonStyle(PaperButtonStyle())
        .padding(18)
        .frame(width: 380)
    }
}

/// "Add Account": first the sign-ins already on this Mac, then one row per provider and how it signs in.
struct AIProviderPicker: View {
    var borrowable: [AIProvider] = []
    var pick: (AIProvider) -> Void
    var borrow: (AIProvider) -> Void = { _ in }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Add Account").font(Theme.display(18)).padding(.bottom, 8).accessibilityAddTraits(.isHeader)
            if !borrowable.isEmpty {
                SettingsCaption("Already on this Mac").padding(.bottom, 4)
                ForEach(borrowable, id: \.self) { p in row(p, "Use \(AIAccountsPane.cliName(p))’s Sign-In", "Read only") { borrow(p) } }
                SettingsCaption("Sign in").padding(.top, 14).padding(.bottom, 4)
            }
            ForEach(AIProvider.allCases) { p in row(p, p.name, p.signInKind) { pick(p) } }
        }
    }

    private func row(_ p: AIProvider, _ title: String, _ kind: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ProviderMarkView(p, size: 18)
                Text(title).font(.system(size: 13))
                Spacer()
                Text(kind).font(.system(size: 11)).foregroundStyle(Theme.muted)
                HeronIconView(.chevronRight, size: 12, weight: 2).foregroundStyle(Theme.muted)
            }
            .padding(.vertical, 8).padding(.horizontal, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .top) { DashedRule() }
        .accessibilityLabel("\(title), \(kind)")
    }
}

/// One sign-in step: the browser with a paste field, OpenCode's device code, the Antigravity CLI's
/// check, a failure, done.
/// Takes the step as a value so heron-snap can draw each one.
public struct AISignInStepView: View {
    var step: AISignInFlow.Step
    var flow: AISignInFlow?
    /// "Try Again", after a failure or with the browser open: the same sign-in from the start.
    var retry: () -> Void
    var done: () -> Void
    @Environment(AppServices.self) private var services
    @State private var code = ""

    public init(step: AISignInFlow.Step, flow: AISignInFlow?, retry: @escaping () -> Void, done: @escaping () -> Void) {
        self.step = step; self.flow = flow; self.retry = retry; self.done = done
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch step {
            case .idle:
                EmptyView()
            case .browser(let p, _):
                Text("\(p.name) · browser sign-in").font(.system(size: 13, weight: .bold)).padding(.bottom, 8)
                note("Finish signing in in your browser. If it does not come back, paste the code here.")
                TextField("Code", text: $code)
                    .textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced))
                    .onSubmit { submit() }
                    .padding(.vertical, 10)
                HStack(spacing: 6) {
                    Button("Cancel", action: done).keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Try Again") {
                        code = ""; retry()
                    }
                    Button("Continue") { submit() }.keyboardShortcut(.defaultAction).disabled(code.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            case .device(let dc):
                Text("OpenCode · device code").font(.system(size: 13, weight: .bold)).padding(.bottom, 8)
                note("Enter this code in the OpenCode Console")
                Text(dc.userCode).font(.system(size: 26, weight: .bold, design: .monospaced)).tracking(3).textSelection(.enabled)
                    .padding(.vertical, 10)
                    .accessibilityLabel("Code \(dc.userCode.map(String.init).joined(separator: " "))")
                HStack(spacing: 6) {
                    Button("Copy Code") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(dc.userCode, forType: .string)
                    }
                    Button("Open Browser") { services.openURL(dc.verificationURL) }.keyboardShortcut(.defaultAction)
                    Spacer()
                    Button("Cancel", action: done).keyboardShortcut(.cancelAction)
                }
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    note("Waiting for OpenCode… then pick a workspace")
                }
                .padding(.top, 10)
            case .checking(let p):
                Text("\(p.name) · the CLI’s sign-in").font(.system(size: 13, weight: .bold)).padding(.bottom, 8)
                note("Heron runs “agy usage”, which only reads. It never sees your Google sign-in.")
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    note("Asking the Antigravity CLI…")
                    Spacer()
                    Button("Cancel", action: done).keyboardShortcut(.cancelAction)
                }
                .padding(.top, 14)
            case .failed(let message):
                Text("Couldn’t sign in").font(.system(size: 13, weight: .bold)).padding(.bottom, 8)
                Text(message).font(.system(size: 12)).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Spacer()
                    Button("Cancel", action: done).keyboardShortcut(.cancelAction)
                    Button("Try Again", action: retry).keyboardShortcut(.defaultAction)
                }
                .padding(.top, 14)
            case .done(let label):
                Text("Added \(label)").font(.system(size: 13, weight: .bold)).padding(.bottom, 8)
                note("Its limits show after the first reading, in a few seconds.")
                HStack {
                    Spacer(); Button("Done", action: done).keyboardShortcut(.defaultAction)
                }.padding(.top, 14)
            case .renewed(let label):
                Text("Signed in again: \(label)").font(.system(size: 13, weight: .bold)).padding(.bottom, 8)
                note("Its limits update in a few seconds.")
                HStack {
                    Spacer(); Button("Done", action: done).keyboardShortcut(.defaultAction)
                }.padding(.top, 14)
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
    }

    private func submit() {
        let c = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !c.isEmpty else { return }
        flow?.submitPasted(c)
    }
}
