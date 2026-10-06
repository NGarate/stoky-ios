import SwiftUI

/// The app. One scene, one root, the account store injected at the top.
///
/// Phase 2 of `docs/PLAN.md` fills this in: background task registration,
/// the GRDB-backed queue, reachability-driven drains. What is here now is the
/// shape the rest hangs from, and it has not been compiled: this repository
/// has no Mac in its loop yet (see `docs/STATUS.md`).
@main
struct StokyApp: App {
    @State private var accounts = AccountStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(accounts)
                .tint(Color.stokyPrimary)
        }
    }
}
