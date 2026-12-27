import StokyCore
import SwiftUI

/// "Tu cuenta" (`src/components/session/AccountPanel.tsx`): who is signed in,
/// the places no tab lists, and the way out.
struct AccountSheet: View {
    /// Closes the sheet and opens the route.
    let onOpen: (Route) -> Void

    @Environment(Accounts.self) private var accounts
    @Environment(AccountSession.self) private var session
    @State private var addsAccount = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            HStack(spacing: Spacing.m) {
                Avatar(name: session.name, email: session.email)
                VStack(alignment: .leading, spacing: 0) {
                    Text(session.name).font(.stokyBodyMedium).foregroundStyle(Color.stokyForeground)
                    Text(session.email).font(.stokySmall).foregroundStyle(Color.stokyMutedForeground)
                }
            }
            .accessibilityElement(children: .combine)
            link("navigation.settings", .settings, to: .settings)
            link("navigation.kitchenScreen", .cookingPot, to: .kitchen)
            SignOutControl { onOpen(.unsavedChanges) }
            otherAccounts
        }
        .stokySheet(title: Messages.text("navigation.account"))
        .sheet(isPresented: $addsAccount) { SignInSheet(accounts.signIn()) }
    }

    private func link(_ key: String, _ glyph: Glyph, to route: Route) -> some View {
        Button {
            onOpen(route)
        } label: {
            Label(Messages.text(key), glyph: glyph)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.stoky(.outline, fullWidth: true))
    }

    /// Not on the web: a browser has a profile for each.
    @ViewBuilder private var otherAccounts: some View {
        ForEach(accounts.sessions) { other in
            if other.id != session.id {
                Button {
                    accounts.open(other)
                } label: {
                    Text(Messages.app("accounts.open", ["name": other.name, "server": other.serverName]))
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.stoky(.outline, fullWidth: true))
            }
        }
        Button(Messages.app("accounts.add")) { addsAccount = true }
            .buttonStyle(.stoky(.link))
    }
}

/// `src/components/session/SignOutButton.tsx`: it asks in place before it goes,
/// and says what would go with it.
struct SignOutControl: View {
    private enum Failure {
        case unsent, serverNotTold, notRemoved
    }

    /// Nil where there is nowhere to go.
    var onSeeUnsaved: (() -> Void)?

    @Environment(Accounts.self) private var accounts
    @Environment(AccountSession.self) private var session
    @State private var isAsking = false
    @State private var isWorking = false
    @State private var failure: Failure?

    private var pending: Int { session.queue.state.pending.count }
    private var refused: Int { session.queue.state.failed.count }

    var body: some View {
        if isAsking {
            question
        } else {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Button(Messages.text("session.signOut")) { isAsking = true }
                    .buttonStyle(.stoky())
                Text(Messages.text("session.signOutShared"))
                    .font(.stokySmall)
                    .foregroundStyle(Color.stokyMutedForeground)
            }
        }
    }

    private var question: some View {
        Banner(Messages.text("session.signOutTitle"), urgent: true) {
            if pending > 0 { Text(Messages.text("session.signOutPending", ["count": pending])) }
            if refused > 0 {
                // Sending first cannot save these, so they are said apart.
                Text(Messages.text("session.endSessionUnsaved", ["count": refused]))
                if let onSeeUnsaved {
                    Button(Messages.text("offline.seeUnsaved"), action: onSeeUnsaved)
                        .buttonStyle(.stoky(.outline, size: .small))
                }
            }
            if pending + refused == 0 { Text(Messages.text("session.signOutClean")) }
            if let failure { Text(message(failure)).fontWeight(.semibold) }
            FlowLayout {
                if pending > 0 {
                    Button(isWorking ? Messages.text("session.signOutWorking") : Messages.text("session.signOutSendFirst")) {
                        leave { try await accounts.sendAndSignOut(session) }
                    }
                    .buttonStyle(.stoky())
                }
                Button(confirmLabel) {
                    let tellingServer = failure != .serverNotTold
                    leave { try await accounts.signOut(session, tellingServer: tellingServer) }
                }
                .buttonStyle(.stoky(pending + refused > 0 || failure == .serverNotTold ? .destructive : .primary))
                Button(Messages.text("session.signOutCancel")) {
                    isAsking = false
                    failure = nil
                }
                .buttonStyle(.stoky(.outline))
            }
            .disabled(isWorking)
        }
    }

    private var confirmLabel: String {
        if isWorking { return Messages.text("session.signOutWorking") }
        if failure == .serverNotTold { return Messages.app("signOut.anyway") }
        return Messages.text(pending + refused > 0 ? "session.signOutDiscard" : "session.signOut")
    }

    private func message(_ failure: Failure) -> String {
        switch failure {
        case .unsent: Messages.text("session.signOutFailedUnsent")
        case .serverNotTold: Messages.app("signOut.serverNotTold")
        case .notRemoved: Messages.app("signOut.notRemoved")
        }
    }

    private func leave(_ how: @escaping () async throws -> Void) {
        isWorking = true
        Task {
            do {
                try await how()
            } catch Accounts.SignOutError.unsent {
                failure = .unsent
            } catch Accounts.SignOutError.serverNotTold {
                failure = .serverNotTold
            } catch {
                failure = .notRemoved
            }
            isWorking = false
        }
    }
}
