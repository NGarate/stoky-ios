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
            SyncBanner()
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
            SignOutControl()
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

/// `src/components/session/SignOutButton.tsx`: it asks in place before it goes.
struct SignOutControl: View {
    private enum Failure {
        case serverNotTold, notRemoved
    }

    @Environment(Accounts.self) private var accounts
    @Environment(AccountSession.self) private var session
    @State private var isAsking = false
    @State private var isWorking = false
    @State private var failure: Failure?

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
            // What the write queue still holds is said here instead, with the
            // button that sends it first.
            Text(Messages.text("session.signOutClean"))
            if let failure {
                Text(Messages.app(failure == .serverNotTold ? "signOut.serverNotTold" : "signOut.notRemoved"))
                    .fontWeight(.semibold)
            }
            FlowLayout {
                Button(confirmLabel, action: signOut)
                    .buttonStyle(.stoky(failure == .serverNotTold ? .destructive : .primary))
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
        return failure == .serverNotTold ? Messages.app("signOut.anyway") : Messages.text("session.signOut")
    }

    private func signOut() {
        isWorking = true
        Task {
            do {
                try await accounts.signOut(session, tellingServer: failure != .serverNotTold)
            } catch Accounts.SignOutError.serverNotTold {
                failure = .serverNotTold
            } catch {
                failure = .notRemoved
            }
            isWorking = false
        }
    }
}
