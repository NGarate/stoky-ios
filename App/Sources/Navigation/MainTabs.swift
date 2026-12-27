import Accessibility
import StokyCore
import SwiftUI

nonisolated enum AppTab: Hashable, Sendable {
    case dashboard, shopping, inventory, receipts
}

/// The web's four destinations, in its order and words
/// (`PHONE_DESTINATIONS` in `src/components/dashboard/navigation.ts`), the
/// same for every role. Cocina and Configuración are behind the avatar and
/// open inside whichever tab the person is on.
struct MainTabs: View {
    private let landing: LandingScreen
    @State private var tab: AppTab
    @Environment(AccountSession.self) private var session

    /// Only the first `landing` counts: choosing another in Configuración is
    /// for the next launch, and moves nobody now.
    init(landing: LandingScreen) {
        self.landing = landing
        tab = landing == .shopping ? .shopping : .dashboard
    }

    var body: some View {
        TabView(selection: $tab) {
            Tab(value: AppTab.dashboard) {
                TabStack(root: .dashboard, path: landing == .kitchen ? [.kitchen] : [])
            } label: {
                label("navigation.dashboard", .house)
            }
            Tab(value: AppTab.shopping) {
                TabStack(root: .shopping)
            } label: {
                label("navigation.shoppingShort", .shoppingCart)
            }
            Tab(value: AppTab.inventory) {
                TabStack(root: .inventory())
            } label: {
                label("navigation.inventory", .package)
            }
            Tab(value: AppTab.receipts) {
                TabStack(root: .receipts)
            } label: {
                label("navigation.receipts", .receipt)
            }
        }
        .onChange(of: session.needsSignIn) {
            // Once, here: the banner that says it is drawn by every screen.
            if session.needsSignIn {
                AccessibilityNotification.Announcement(Messages.text("security.passkeysSignedOut")).post()
            }
        }
    }

    private func label(_ key: String, _ glyph: Glyph) -> some View {
        Label {
            Text(Messages.text(key))
        } icon: {
            glyph.image
        }
    }
}

/// One tab: its stack of screens, and the avatar on the first of them.
private struct TabStack: View {
    @State private var navigator: Navigator
    @State private var showsAccount = false
    @Environment(AccountSession.self) private var session

    init(root: Route, path: [Route] = []) {
        navigator = Navigator(root: root, path: path)
    }

    var body: some View {
        NavigationStack(path: $navigator.path) {
            RouteView(route: navigator.root)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) { avatar }
                        .sharedBackgroundVisibility(.hidden)
                }
                .navigationDestination(for: Route.self) { route in
                    RouteView(route: route)
                }
        }
        .environment(navigator)
        .sheet(isPresented: $showsAccount) {
            AccountSheet { route in
                showsAccount = false
                navigator.push(route)
            }
        }
    }

    private var avatar: some View {
        Button {
            showsAccount = true
        } label: {
            Avatar(name: session.name, email: session.email)
                .frame(minWidth: Metrics.minimumTarget, minHeight: Metrics.minimumTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(Messages.text("navigation.accountOf", ["name": session.name])))
    }
}
