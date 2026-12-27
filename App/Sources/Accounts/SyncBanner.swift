import StokyCore
import SwiftUI

/// The state of what this device has not sent, first in the content of every
/// signed-in screen, above its `PageHeader`. Until the write queue is wired it
/// knows one thing: that the session has ended.
struct SyncBanner: View {
    @Environment(Accounts.self) private var accounts
    @Environment(AccountSession.self) private var session
    @State private var signsIn = false

    var body: some View {
        if session.needsSignIn {
            Banner(Messages.text("security.passkeysSignedOut"), urgent: true) {
                Button(Messages.text("offline.signInAgain")) { signsIn = true }
                    .buttonStyle(.stoky(.outline, size: .small))
            }
            .sheet(isPresented: $signsIn) { SignInSheet(accounts.signIn(again: session)) }
        }
    }
}
