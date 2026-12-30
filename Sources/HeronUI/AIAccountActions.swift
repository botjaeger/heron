import HeronCore
import SwiftUI

// What the Heron window can do with the AI accounts: add one, open its options, sign in again,
// remove it. The window keeps one of these, so the AI Usage page's header, AI Accounts and the
// panel's links open the same sheets.

@MainActor @Observable final class AIAccountActions {
    struct AccountID: Identifiable, Hashable { var id: String }

    var adding = false
    /// The account whose options are open.
    var sheetAccount: AccountID?
    /// The account whose removal asks first.
    var removing: AIAccount?
    /// The account signing in again.
    var renewing: AIAccount?
    /// Made on first use and kept, so a sheet never sees it missing (an empty sheet locked the window).
    @ObservationIgnored private var made: AISignInFlow?

    func flow(_ ai: AIUsageService, _ services: AppServices) -> AISignInFlow {
        if let made { return made }
        let flow = AISignInFlow(service: ai, openURL: { [services] in services.openURL($0) })
        made = flow
        return flow
    }

    func cancelSignIn() { made?.cancel() }

    func add() { cancelSignIn(); adding = true }

    /// "Sign In Again…": the sign-in starts at once.
    func signInAgain(_ account: AIAccount, ai: AIUsageService, services: AppServices) {
        flow(ai, services).renew(account)
        renewing = account
    }

    /// What a route asks for besides its page: an account's options, its sign-in, or the add sheet.
    func open(_ route: SettingsRoute, ai: AIUsageService?, services: AppServices) {
        guard let id = route.account, let ai else { return }
        if id == SettingsRoute.addAccount { add(); return }
        guard let account = ai.accounts.first(where: { $0.id == id }) else { return }
        if route.signIn { signInAgain(account, ai: ai, services: services) } else { sheetAccount = AccountID(id: id) }
    }
}

/// The sheets of `AIAccountActions`, over the Heron window.
struct AIAccountSheets: ViewModifier {
    @Bindable var actions: AIAccountActions
    @Environment(AppSettings.self) private var settings
    @Environment(AppServices.self) private var services
    @Environment(AIUsageService.self) private var ai: AIUsageService?

    func body(content: Content) -> some View {
        if let ai {
            let flow = actions.flow(ai, services)
            content
                .sheet(item: $actions.removing) { account in
                    PaperConfirm(
                        title: "Remove \(account.provider.name)?", message: "\(account.label): \(account.removeNote)", action: "Remove Account",
                        confirm: {
                            settings.aiUsage = settings.aiUsage.forgetting(account: account.id)
                            ai.remove(account.id)
                            actions.removing = nil
                        }, cancel: { actions.removing = nil })
                }
                .sheet(isPresented: $actions.adding, onDismiss: { actions.cancelSignIn() }, content: { AIAddAccountSheet(flow: flow) { actions.adding = false } })
                .sheet(
                    item: $actions.renewing, onDismiss: { actions.cancelSignIn() },
                    content: { account in
                        Group {
                            if flow.step == .idle {
                                // Until the browser or the code is ready: never an empty sheet, always a way out.
                                AISignInStartingView(account: account) { actions.renewing = nil }
                            } else {
                                AISignInStepView(step: flow.step, flow: flow, retry: { flow.renew(account) }, done: { actions.renewing = nil })
                            }
                        }
                        .buttonStyle(PaperButtonStyle())
                        .padding(18)
                        .frame(width: 380)
                    }
                )
                .sheet(
                    item: $actions.sheetAccount, onDismiss: { actions.cancelSignIn() },
                    content: { item in AIAccountSheet(accountID: item.id, flow: flow) { actions.sheetAccount = nil } })
        } else {
            content
        }
    }
}
