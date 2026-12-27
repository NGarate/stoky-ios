import Network
import StokyCore
import SwiftUI

/// Who is here decides what is drawn: nobody, the form; somebody, their tabs.
struct RootView: View {
    @Environment(Accounts.self) private var accounts
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(ThemeMode.key) private var theme = ThemeMode.system

    var body: some View {
        content
            .preferredColorScheme(theme.colorScheme)
            .onChange(of: scenePhase, initial: true) {
                switch scenePhase {
                case .active:
                    // Again on every return, for the device that was locked the first time.
                    accounts.load()
                    accounts.resume()
                case .background:
                    BackgroundTime.run { [accounts] in await accounts.finishSending() }
                default:
                    break
                }
            }
            .task {
                for await path in NWPathMonitor() {
                    accounts.network(isOnline: path.status != .unsatisfied)
                }
            }
    }

    @ViewBuilder private var content: some View {
        switch accounts.state {
        case .loading:
            Color.stokyBackground.ignoresSafeArea()
        case .unreadable:
            PageScaffold(title: "Stoky", width: .form) {
                EmptyState(title: Messages.app("accounts.unreadable"), message: Messages.app("accounts.unreadableHint")) {
                    Button(Messages.text("household.retry")) { accounts.load() }
                        .buttonStyle(.stoky())
                }
            }
        case .ready:
            if let session = accounts.active {
                SignedInView()
                    .environment(session)
                    .environment(session.reads)
                    // Another account starts from its own first screen.
                    .id(session.id)
            } else {
                SignInScreen(accounts.signIn())
            }
        }
    }
}

/// `src/app/page.tsx`: the chosen screen, the kitchen's, or the question.
private struct SignedInView: View {
    @Environment(AccountSession.self) private var session
    @State private var phase = LoadPhase.loading

    var body: some View {
        // A container that stays while its content changes, so `task` runs once,
        // and again when the person has signed in again.
        ZStack { content }
            .task(id: session.needsSignIn) { await load() }
    }

    @ViewBuilder private var content: some View {
        switch session.landing {
        case .screen(let landing):
            MainTabs(landing: landing)
        case .ask:
            StartScreenQuestion()
        case .unknown:
            PageScaffold(title: "Stoky", width: .form) {
                SyncBanner()
                PageState(phase: phase) { Task { await load() } }
                // The avatar that holds it is not drawn yet.
                if phase == .failed { SignOutControl() }
            }
        }
    }

    private func load() async {
        guard !session.needsSignIn else {
            phase = .failed
            return
        }
        phase = .loading
        do {
            try await session.refresh()
        } catch {
            phase = .failed
        }
    }
}
