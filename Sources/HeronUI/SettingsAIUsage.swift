import AppKit
import HeronCore
import SwiftUI

// Settings › AI Usage (design: SettingsAIUsage, AIAccounts): the accounts and their sheets, how
// usage shows, the thresholds, which states notify, Privacy Mode, the global shortcut and the
// command line.

// MARK: - Environment

private struct SettingsAIAccountKey: EnvironmentKey { static let defaultValue: String? = nil }
private struct SettingsAISignInKey: EnvironmentKey { static let defaultValue = false }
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
    /// The AI account whose sheet Settings › AI Usage opens with (`SettingsRoute.aiUsage(account:)`).
    var settingsAIAccount: String? {
        get { self[SettingsAIAccountKey.self] }
        set { self[SettingsAIAccountKey.self] = newValue }
    }
    /// That account's "Sign in again…" starts at once, in place of its sheet (`SettingsRoute.aiSignIn(account:)`).
    var settingsAISignIn: Bool {
        get { self[SettingsAISignInKey.self] }
        set { self[SettingsAISignInKey.self] = newValue }
    }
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

/// Two columns from the top, the width shared `first` to `second`.
struct SplitColumns: Layout {
    var first: CGFloat
    var second: CGFloat
    /// `second` while the two share less than 700 pt: the first column needs the room more there.
    var narrow: CGFloat
    var spacing: CGFloat

    private func widths(_ width: CGFloat) -> [CGFloat] {
        let second = width < 700 ? narrow : second
        let room = max(0, width - spacing), left = (room * first / (first + second)).rounded()
        return [left, room - left]
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 640, height: 0)).width
        let heights = zip(subviews, widths(width)).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }
        return CGSize(width: width, height: heights.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (view, width) in zip(subviews, widths(bounds.width)) {
            view.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading, proposal: ProposedViewSize(width: width, height: nil))
            x += width + spacing
        }
    }
}

/// Settings › AI Usage.
struct AIUsagePane: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AppServices.self) private var services
    @Environment(AIUsageService.self) private var ai
    @Environment(\.settingsAIAccount) private var routedAccount
    @Environment(\.settingsAISignIn) private var routedSignIn
    @Environment(\.aiCLIPresence) private var cli
    @Environment(\.settingsNavigate) private var navigate
    /// Made on first use (a reference, so the sheets never see it missing: an empty sheet locked the window).
    @State private var flows = FlowHolder()
    @State private var adding = false
    @State private var sheetAccount: AccountID?
    @State private var dragging: String?
    @State private var over: String?
    @State private var tab: Tab
    /// The account whose Remove… asks first.
    @State private var removing: AIAccount?
    /// The account signing in again.
    @State private var renewing: AIAccount?
    /// The CLI whose sign-in the add sheet is borrowing (its "Try again" borrows again).
    @State private var borrowing: AIProvider?

    struct AccountID: Identifiable, Hashable { var id: String }

    init(tab: Tab = .usage) { _tab = State(initialValue: tab) }

    /// Holds the sign-in flow, created the first time anything needs it. A class in `@State`, so
    /// creating it inside `body` or a sheet changes no state and never re-renders.
    @MainActor final class FlowHolder {
        private var made: AISignInFlow?
        func flow(_ ai: AIUsageService, _ services: AppServices) -> AISignInFlow {
            if let made { return made }
            let f = AISignInFlow(service: ai, openURL: { [services] in services.openURL($0) })
            made = f
            return f
        }
        var existing: AISignInFlow? { made }
    }

    private var flow: AISignInFlow { flows.flow(ai, services) }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            PageHeading(label: "Accounts", title: "AI usage") {
                HStack(spacing: 10) {
                    CompactSegments(title: "Usage or settings", selection: $tab, options: [(Tab.usage, "Usage"), (.settings, "Settings")], size: 13)
                    Button("Add account…") {
                        flow.cancel(); borrowing = nil; adding = true
                    }
                }
            }
            switch tab {
            case .usage: AIUsageCards(remove: { id in removing = ai.accounts.first { $0.id == id } }, signIn: { id in ai.accounts.first { $0.id == id }.map(signInAgain) })
            case .settings: settingsTab
            }
        }
        .sheet(item: $removing) { account in
            PaperConfirm(
                title: "Remove \(account.provider.name)?", message: "\(account.label): \(account.removeNote)", action: "Remove Account",
                confirm: {
                    settings.aiUsage = settings.aiUsage.forgetting(account: account.id)
                    ai.remove(account.id)
                    removing = nil
                }, cancel: { removing = nil })
        }
        .onAppear {
            if routedSignIn, let account = ai.accounts.first(where: { $0.id == routedAccount }) { signInAgain(account); return }
            // A route with an account (its sheet, Add account…, Settings) opens the Settings side.
            if routedAccount != nil { tab = .settings }
            if routedAccount == SettingsRoute.addAccount { flow.cancel(); borrowing = nil; adding = true }
            if let id = routedAccount, ai.accounts.contains(where: { $0.id == id }) { sheetAccount = AccountID(id: id) }
        }
        .sheet(
            isPresented: $adding, onDismiss: { flows.existing?.cancel() },
            content: {
                AIAddAccountSheet(flow: flow, borrowed: borrowing) { adding = false }
            }
        )
        .sheet(
            item: $renewing, onDismiss: { flows.existing?.cancel() },
            content: { account in
                Group {
                    if flow.step == .idle {
                        // Until the browser or the code is ready: never an empty sheet, always a way out.
                        AISignInStartingView(account: account) { renewing = nil }
                    } else {
                        AISignInStepView(step: flow.step, flow: flow, retry: { flow.renew(account) }, done: { renewing = nil })
                    }
                }
                .padding(18)
                .frame(width: 380)
            }
        )
        .sheet(
            item: $sheetAccount, onDismiss: { flows.existing?.cancel() },
            content: { item in
                AIAccountSheet(accountID: item.id, flow: flow) { sheetAccount = nil }
            }
        )
    }

    /// "Sign in again…" on a card or an account's row: the sign-in starts at once.
    private func signInAgain(_ account: AIAccount) {
        flow.renew(account)
        renewing = account
    }

    /// The page's Usage | Settings choice; an account routed here opens Settings.
    enum Tab: Hashable { case usage, settings }

    /// Settings: the accounts in order and the shortcut on the left; the menu bar card, how usage
    /// shows, the thresholds and the alerts on the right, in the wider column.
    private var settingsTab: some View {
        @Bindable var settings = settings
        return SplitColumns(first: 1, second: 1.3, narrow: 1.1, spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                accounts
                AIToolsGroup()
            }
            VStack(alignment: .leading, spacing: 0) {
                AICardOptions()
                SettingsGroup("Display") {
                    SettingsRow(title: "Show usage as", subtitle: "Click any amount to flip it", first: true) {
                        CompactSegments(title: "Show usage as", selection: $settings.aiUsage.display, options: [(.left, "48% left"), (.used, "52% used")])
                    }
                    SettingsRow(title: "Reset times", subtitle: "Click any reset to flip it", stacked: true) {
                        CompactSegments(
                            title: "Reset times", selection: $settings.aiUsage.resetFormat,
                            options: [(.countdown, "Resets 3h 25m"), (.clock, "Resets Wed 4:00 PM")])
                    }
                    SettingsRow(title: "Pace marks", subtitle: "Where an even pace would be by now") {
                        SettingsSwitch(title: "Pace marks", isOn: $settings.aiUsage.paceMarks)
                    }
                    SettingsRow(title: "Providers as", subtitle: "Here, the card and the panel") {
                        CompactSegments(title: "Providers as", selection: $settings.aiUsage.providersAs, options: [(.logo, "Logo"), (.name, "Name")])
                    }
                }
                thresholds
                alerts
            }
        }
    }

    // MARK: Accounts

    /// The borrow buttons to offer: only for a CLI signed in on this Mac, and not once its sign-in is added.
    static func borrowable(_ cli: AICLIPresence, accounts: [AIAccount]) -> [AIProvider] {
        var out: [AIProvider] = []
        if cli.claudeCode, !accounts.contains(where: { $0.extras["identity"] == "borrowed:claude" }) { out.append(.claude) }
        if cli.codex, !accounts.contains(where: { $0.extras["identity"] == "borrowed:codex" }) { out.append(.codex) }
        if cli.antigravity, !accounts.contains(where: { $0.extras["identity"] == "borrowed:antigravity" }) { out.append(.antigravity) }
        return out
    }

    /// "Accounts · in order": every surface lists the accounts in this order (the overview card,
    /// the menu bar, the panel); drag a row to move it.
    private var accounts: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                SettingsCaption("Accounts · in order")
                Spacer(minLength: 8)
                if ai.accounts.count > 1 { Text("Drag to reorder").font(.system(size: 12)).foregroundStyle(Theme.muted) }
            }
            .padding(.bottom, 4)
            if ai.accounts.isEmpty {
                Text("No accounts. Add one to see its limits.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 14)
            }
            ForEach(Array(ai.accounts.enumerated()), id: \.element.id) { index, account in
                accountRow(account, last: index == ai.accounts.count - 1)
            }
            let borrowable = Self.borrowable(cli, accounts: ai.accounts)
            if !borrowable.isEmpty {
                // One under the other when they do not fit side by side.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { borrowButtons(borrowable) }
                    VStack(alignment: .leading, spacing: 8) { borrowButtons(borrowable) }
                }
                .padding(.top, 10)
            }
        }
        .padding(14)
        .paperSheet(Theme.sheet)
        .dragReorderList(dragging: $dragging, over: $over)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Accounts")
    }

    private func borrowButtons(_ providers: [AIProvider]) -> some View {
        ForEach(providers, id: \.self) { provider in
            Button("Use \(Self.cliName(provider))’s sign-in") {
                borrowing = provider; flow.borrow(provider); adding = true
            }
            .fixedSize()
        }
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

    /// Lines an account's name may take: two for words, one for a single long word.
    static func labelLines(_ label: String) -> Int { label.contains(" ") ? 2 : 1 }

    private func accountRow(_ account: AIAccount, last: Bool) -> some View {
        let status = Self.status(ai.readings[account.id], refreshing: ai.refreshing.contains(account.id))
        return HStack(spacing: 12) {
            GripDots()
            Button {
                sheetAccount = AccountID(id: account.id)
            } label: {
                HStack(spacing: 12) {
                    AIAccountMark(account: account, initials: ai.initials(account), size: 18, asName: settings.aiUsage.providersAs == .name)
                        .frame(minWidth: 32, minHeight: 32)
                        .padding(.horizontal, settings.aiUsage.providersAs == .name ? 6 : 0)
                        .background(PaperWell(radius: 6))
                    VStack(alignment: .leading, spacing: 1) {
                        // A name of words wraps; one long word (an email) is shortened in the middle,
                        // never broken across lines.
                        Text(account.label).font(.system(size: 14, weight: .semibold))
                            .lineLimit(Self.labelLines(account.label)).truncationMode(.middle).fixedSize(horizontal: false, vertical: true)
                        // The whole of how it signs in: "(borrowed, read-only)" is never cut.
                        Text(Self.subtitle(account, plan: ai.readings[account.id]?.plan)).font(.system(size: 12)).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        if status.problem || ai.readings[account.id] == nil {
                            Text(status.text).font(.system(size: 12, weight: .semibold)).foregroundStyle(status.problem ? Theme.warning : Theme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(account.provider.name), \(account.label), \(status.text)")
            // Text actions, as on the Usage side's cards: the name keeps the room.
            VStack(alignment: .trailing, spacing: 4) {
                Button("Manage…") { sheetAccount = AccountID(id: account.id) }
                    .buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.navyText)
                if ai.signInExpired(account.id) { AISignInAgainButton(account: account) { signInAgain(account) } }
                Button {
                    removing = account
                } label: {
                    Text("Remove…").font(.system(size: 12)).foregroundStyle(Theme.warning)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(account.label)")
            }
            .fixedSize()
        }
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) { if !last { DashedRule() } }
        .help("Drag to reorder")
        .dragReorder(account.id, payload: account.id, dragging: $dragging, over: $over) { from, to in
            if let m = Self.moveTarget(ai.accounts.map(\.id), from: from, onto: to) { ai.move(from: m.from, to: m.to) }
        }
    }

    /// "Browser sign-in · Max", "Claude Code’s sign-in (borrowed, read-only) · Pro".
    static func subtitle(_ a: AIAccount, plan: String?) -> String {
        let how: String
        switch (a.signIn, a.provider) {
        case (.borrowed, .claude): how = "Claude Code’s sign-in (borrowed, read-only)"
        case (.borrowed, .antigravity): how = "Antigravity CLI’s sign-in (borrowed, read-only)"
        case (.borrowed, _): how = "Codex CLI’s sign-in (borrowed, read-only)"
        case (.oauth, .opencode): how = "Device code sign-in"
        case (.oauth, _): how = "Browser sign-in"
        }
        return [how, plan].compactMap { $0 }.joined(separator: " · ")
    }

    /// The row's chip: the problem, "Checking…" before a first answer, otherwise OK.
    static func status(_ r: AIReading?, refreshing: Bool) -> (text: String, problem: Bool) {
        if let p = r?.problem { return (p.message, true) }
        if r == nil { return (refreshing ? "Checking…" : "Not read yet", false) }
        return ("OK", false)
    }

    // MARK: Thresholds

    static func settingWarning(_ t: AIThresholds, to w: Int) -> AIThresholds { AIThresholds(warning: w, critical: t.critical) }
    static func settingCritical(_ t: AIThresholds, to c: Int) -> AIThresholds { AIThresholds(warning: t.warning, critical: c) }

    private var thresholds: some View {
        let t = settings.aiUsage.thresholds
        return SettingsGroup("Thresholds") {
            SettingsRow(title: "Warning", subtitle: "20% to 70% left", first: true, indent: 12) {
                stepper("Warning", value: t.warning, range: AIThresholds.warningRange) { settings.aiUsage.thresholds = Self.settingWarning(t, to: $0) }
            }
            .overlay(alignment: .leading) { dot(Theme.caution) }
            SettingsRow(title: "Critical", subtitle: "5% to 25% left; stays under Warning", indent: 12) {
                stepper("Critical", value: t.critical, range: AIThresholds.criticalRange.lowerBound...min(AIThresholds.criticalRange.upperBound, t.warning - 5)) {
                    settings.aiUsage.thresholds = Self.settingCritical(t, to: $0)
                }
            }
            .overlay(alignment: .leading) { dot(Theme.warning) }
        }
    }

    private func dot(_ color: Color) -> some View {
        Circle().fill(color).frame(width: 6, height: 6).padding(.leading, 14).accessibilityHidden(true)
    }

    private func stepper(_ title: String, value: Int, range: ClosedRange<Int>, set: @escaping @MainActor (Int) -> Void) -> some View {
        HStack(spacing: 6) {
            Text("\(value)% left").font(.system(size: 13, weight: .medium)).monospacedDigit().fixedSize()
            Stepper(title, value: Binding(get: { value }, set: { v in MainActor.assumeIsolated { set(v) } }), in: range, step: 5).labelsHidden()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .accessibilityValue("\(value)% left")
    }

    // MARK: Alerts

    /// "On: warning, critical." The switches are on the Alerts page.
    static func alertSummary(_ notify: Set<AIUsageSettings.Alert>) -> String {
        let names: [(AIUsageSettings.Alert, String)] = [(.warning, "warning"), (.critical, "critical"), (.burningFast, "burning fast"), (.useItOrLoseIt, "use it or lose it")]
        let on = names.filter { notify.contains($0.0) }.map(\.1)
        return on.isEmpty ? "All AI limit alerts are off." : "On: \(on.joined(separator: ", "))."
    }

    private var alerts: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsCaption("Alerts")
            Text(Self.alertSummary(settings.aiUsage.notify)).font(.system(size: 14)).fixedSize(horizontal: false, vertical: true)
            Button("Open Alerts") { navigate?(.alerts) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 22).padding(.vertical, 16)
        .paperSheet(Theme.sheet)
        .padding(.top, 18)
    }

    // MARK: Privacy and tools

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

/// "Tools": the shortcut that opens the AI panel, and the command line. The shortcut's button sits
/// under its text: beside it, the two are wider than the column in a small window.
struct AIToolsGroup: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        let command = AIUsagePane.command(executable: AIUsagePane.executable)
        return SettingsGroup("Tools") {
            SettingsRow(title: "Global shortcut", subtitle: "Opens the AI usage panel from any app", first: true, stacked: true) {
                AIShortcutRecorder(shortcut: $settings.aiUsage.shortcut)
            }
            SettingsRow(title: "Command line", subtitle: "Prints the last readings as JSON; never signs in or refreshes", stacked: true) {
                HStack(spacing: 8) {
                    Text(command).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).lineLimit(4).fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.settingsPreview, in: RoundedRectangle(cornerRadius: 6))
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(command, forType: .string)
                    }
                }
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

/// "Record shortcut", then the next key combination typed; Esc cancels, Delete clears.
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
                Text(recording ? (refused ? "Add ⌘, ⌃ or ⌥" : "Type a shortcut…") : (shortcut ?? "Record shortcut"))
                    .font(.system(size: 12, weight: shortcut == nil || recording ? .regular : .semibold)).monospacedDigit()
                    .frame(minWidth: 110)
            }
            .accessibilityLabel(shortcut.map { "Shortcut \($0). Record another" } ?? "Record shortcut")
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
                Text(([account.provider.name] + [reading?.plan].compactMap { $0 } + [AIUsagePane.signInWord(account)]).joined(separator: " · "))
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
            if ai.signInExpired(account.id) { Button("Sign in again…") { signInAgain(account) } }
            Button("Remove account…", role: .destructive) { confirmRemove = true }.foregroundStyle(Theme.warning)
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

/// "Sign in again…" as a text action, beside Remove… (the usage cards, the account rows).
struct AISignInAgainButton: View {
    var account: AIAccount
    var action: () -> Void
    var body: some View {
        Button("Sign in again…", action: action)
            .buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.navyText)
            .lineLimit(1).fixedSize()
            .accessibilityLabel("Sign in again to \(account.label)")
    }
}

extension AIUsagePane {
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
    /// Set when the sheet shows a borrowed sign-in's outcome.
    var borrowed: AIProvider?
    var close: () -> Void
    @State private var provider: AIProvider = .claude

    public init(flow: AISignInFlow, borrowed: AIProvider? = nil, close: @escaping () -> Void) {
        self.flow = flow; self.borrowed = borrowed; self.close = close
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if flow.step == .idle {
                AIProviderPicker { p in
                    provider = p; flow.start(p)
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
        .padding(18)
        .frame(width: 380)
    }
}

/// "Add account": one row per provider and how it signs in.
struct AIProviderPicker: View {
    var pick: (AIProvider) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Add account").font(.system(size: 13, weight: .bold)).padding(.bottom, 8)
            ForEach(AIProvider.allCases) { p in
                Button {
                    pick(p)
                } label: {
                    HStack(spacing: 10) {
                        ProviderMarkView(p, size: 18)
                        Text(p.name).font(.system(size: 13))
                        Spacer()
                        Text(p.signInKind).font(.system(size: 11)).foregroundStyle(Theme.muted)
                        HeronIconView(.chevronRight, size: 12, weight: 2).foregroundStyle(Theme.muted)
                    }
                    .padding(.vertical, 8).padding(.horizontal, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .overlay(alignment: .top) { Rectangle().fill(Theme.settingsLine).frame(height: 1) }
                .accessibilityLabel("\(p.name), \(p.signInKind)")
            }
        }
    }
}

/// One sign-in step: the browser with a paste field, OpenCode's device code, the Antigravity CLI's
/// check, a failure, done.
/// Takes the step as a value so heron-snap can draw each one.
public struct AISignInStepView: View {
    var step: AISignInFlow.Step
    var flow: AISignInFlow?
    /// "Try again", after a failure or with the browser open: the same sign-in from the start.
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
                    Button("Try again") {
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
                    Button("Copy code") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(dc.userCode, forType: .string)
                    }
                    Button("Open browser") { services.openURL(dc.verificationURL) }.keyboardShortcut(.defaultAction)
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
                    Button("Try again", action: retry).keyboardShortcut(.defaultAction)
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
