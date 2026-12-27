import SwiftUI

/// Stands where a screen will go: its title, and a button to each screen it
/// leads to. It goes when `RouteView` names it no more.
struct PlaceholderScreen: View {
    private let route: Route
    private let leadsTo: [Route]
    @Environment(Navigator.self) private var navigator

    init(_ route: Route, leadsTo: [Route] = []) {
        self.route = route
        self.leadsTo = leadsTo
    }

    var body: some View {
        PageScaffold(title: Messages.text(route.titleKey)) {
            SyncBanner()
            PageHeader(title: Messages.text(route.titleKey)) {
                switch route {
                case .shopping, .prices, .inventory, .products: SectionViews(current: route)
                default: EmptyView()
                }
            }
            ForEach(leadsTo, id: \.self) { next in
                Button(Messages.text(next.titleKey)) { navigator.push(next) }
                    .buttonStyle(.stoky(.outline))
            }
        }
    }
}

private extension Route {
    var titleKey: String {
        switch self {
        case .dashboard: "dashboard.title"
        case .kitchen: "kitchen.title"
        case .shopping, .prices: "shopping.shopTitle"
        case .shoppingLists: "shopping.title"
        case .shoppingList: "shopping.listPageTitle"
        case .priceHistory: "prices.history"
        case .inventory, .products: "inventory.title"
        case .product: "products.detail.loadingTitle"
        case .newProduct: "products.new.title"
        case .adjustStock: "products.adjust.title"
        case .stockHistory: "products.history.title"
        case .scan: "products.scan.title"
        case .moveStock(.add): "inventory.add.title"
        case .moveStock(.consume): "inventory.consume.title"
        case .receipts: "receipts.title"
        case .uploadReceipt: "receipts.upload"
        case .reviewReceipt: "receipts.review"
        case .appliedReceipt: "receipts.applied.loadingTitle"
        case .settings: "settings.hub.title"
        case .people: "household.peopleTitle"
        case .locations: "locations.title"
        case .stores: "stores.title"
        case .security: "security.title"
        case .unsavedChanges: "offline.unsavedTitle"
        case .startScreen: "start.settingsTitle"
        }
    }
}
