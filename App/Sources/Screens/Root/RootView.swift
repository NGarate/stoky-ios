import SwiftUI
import StokyAPI

/// No account → setup. An account → the tabs its role allows. KITCHEN sees
/// the kitchen and the shopping list and nothing that would 403.
struct RootView: View {
    @Environment(AccountStore.self) private var accounts

    var body: some View {
        if let account = accounts.active {
            HouseholdTabs(account: account)
        } else {
            NavigationStack { SetupView() }
        }
    }
}

struct HouseholdTabs: View {
    let account: Account

    var body: some View {
        TabView {
            if account.role != .kitchen {
                Tab(Messages.text("navigation.dashboard"), systemImage: "house") {
                    PlaceholderScreen(titleKey: "navigation.dashboard")
                }
                Tab(Messages.text("navigation.inventory"), systemImage: "shippingbox") {
                    PlaceholderScreen(titleKey: "navigation.inventory")
                }
            }
            Tab(Messages.text("navigation.shopping"), systemImage: "cart") {
                PlaceholderScreen(titleKey: "navigation.shopping")
            }
            Tab(Messages.text("navigation.kitchen"), systemImage: "fork.knife") {
                PlaceholderScreen(titleKey: "navigation.kitchen")
            }
            if account.role != .kitchen {
                Tab(Messages.text("navigation.receipts"), systemImage: "doc.text.viewfinder") {
                    PlaceholderScreen(titleKey: "navigation.receipts")
                }
            }
            Tab(Messages.text("navigation.settings"), systemImage: "gearshape") {
                PlaceholderScreen(titleKey: "navigation.settings")
            }
        }
    }
}

/// Stands where a Phase 3 screen will go, so the shell navigates end to end
/// before any screen exists.
struct PlaceholderScreen: View {
    let titleKey: String

    var body: some View {
        NavigationStack {
            ContentUnavailableView(Messages.text(titleKey), systemImage: "hammer")
                .navigationTitle(Messages.text(titleKey))
        }
    }
}
