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
    private let opensAt: AppTab
    private let path: [Route]
    @State private var tab: AppTab
    @Environment(AccountSession.self) private var session

    /// Only the first `landing` counts: choosing another in Configuración is
    /// for the next launch, and moves nobody now.
    init(landing: LandingScreen) {
        self.init(opensAt: landing == .shopping ? .shopping : .dashboard, path: landing == .kitchen ? [.kitchen] : [])
    }

    init(opensAt: AppTab, path: [Route]) {
        self.opensAt = opensAt
        self.path = path
        tab = opensAt
    }

    var body: some View {
        TabView(selection: $tab) {
            Tab(value: AppTab.dashboard) {
                stack(.dashboard, root: .dashboard)
            } label: {
                label("navigation.dashboard", .house)
            }
            Tab(value: AppTab.shopping) {
                stack(.shopping, root: .shopping)
            } label: {
                label("navigation.shoppingShort", .shoppingCart)
            }
            Tab(value: AppTab.inventory) {
                stack(.inventory, root: .inventory())
            } label: {
                label("navigation.inventory", .package)
            }
            Tab(value: AppTab.receipts) {
                stack(.receipts, root: .receipts)
            } label: {
                label("navigation.receipts", .receipt)
            }
        }
        // Once, here: the banner that says it is drawn by every screen.
        .onChange(of: session.spokenSync) { announceSync() }
    }

    private func stack(_ its: AppTab, root: Route) -> some View {
        TabStack(root: root, path: its == opensAt ? path : [], isOpen: tab == its)
    }

    /// What needs a person interrupts; the rest may go unheard.
    private func announceSync() {
        guard let phrase = session.syncPhrase else { return }
        var announcement = AttributedString(Messages.text(phrase))
        announcement.accessibilitySpeechAnnouncementPriority = session.sync.state.isUrgent ? .high : .low
        AccessibilityNotification.Announcement(announcement).post()
    }

    private func label(_ key: String, _ glyph: Glyph) -> some View {
        Label {
            Text(Messages.text(key))
        } icon: {
            glyph.image
        }
    }
}

/// One tab: its stack of screens, the avatar on the first of them, and the
/// notices over them all.
private struct TabStack: View {
    /// The other tabs are alive too, and would say each notice again.
    private let isOpen: Bool
    @State private var navigator: Navigator
    @State private var showsAccount = false
    @Environment(AccountSession.self) private var session

    init(root: Route, path: [Route] = [], isOpen: Bool) {
        self.isOpen = isOpen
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
        .overlay(alignment: .bottom) {
            if isOpen { SnackbarHost() }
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
