import SwiftUI

/// Which view each route is. Each family replaces its own lines, one route at
/// a time, and nothing else in this file.
struct RouteView: View {
    let route: Route

    var body: some View {
        // A route is a screen: another one never inherits its state.
        screen.id(route)
    }

    @ViewBuilder private var screen: some View {
        switch route {
        // MARK: Inicio: Screens/Home/
        case .dashboard:
            PlaceholderScreen(route, leadsTo: [.moveStock(.add), .moveStock(.consume), .uploadReceipt(), .product(id: "x"), .inventory(restockOnly: true)])
        case .kitchen:
            PlaceholderScreen(route, leadsTo: [.product(id: "x")])

        // MARK: Compra: Screens/Shopping/
        case .shopping:
            PlaceholderScreen(route, leadsTo: [.scan, .shoppingLists, .shoppingList(id: "x")])
        case .shoppingLists:
            PlaceholderScreen(route, leadsTo: [.shoppingList(id: "x")])
        case .shoppingList(_):
            PlaceholderScreen(route, leadsTo: [.priceHistory(productId: "x")])
        case .prices:
            PlaceholderScreen(route, leadsTo: [.priceHistory(productId: "x"), .moveStock(.add), .uploadReceipt()])
        case .priceHistory(_):
            PlaceholderScreen(route)

        // MARK: Inventario: Screens/Inventory/
        case .inventory(_):
            PlaceholderScreen(route, leadsTo: [.moveStock(.add), .product(id: "x"), .newProduct(), .scan])
        case .products:
            PlaceholderScreen(route, leadsTo: [.newProduct(), .product(id: "x"), .adjustStock(productId: "x"), .stockHistory(productId: "x"), .priceHistory(productId: "x")])
        case .product(_):
            PlaceholderScreen(route, leadsTo: [.moveStock(.add), .moveStock(.consume), .adjustStock(productId: "x"), .stockHistory(productId: "x"), .priceHistory(productId: "x")])
        case .newProduct(_, _):
            PlaceholderScreen(route)
        case .adjustStock(_):
            PlaceholderScreen(route)
        case .stockHistory(_):
            PlaceholderScreen(route)
        case .scan:
            PlaceholderScreen(route, leadsTo: [.product(id: "x"), .newProduct(barcode: "8480000000000")])
        case .moveStock(_):
            PlaceholderScreen(route)

        // MARK: Tickets: Screens/Receipts/
        case .receipts:
            PlaceholderScreen(route, leadsTo: [.uploadReceipt(), .reviewReceipt(id: "x"), .appliedReceipt(id: "x")])
        case .uploadReceipt(_):
            PlaceholderScreen(route, leadsTo: [.reviewReceipt(id: "x")])
        case .reviewReceipt(_):
            PlaceholderScreen(route, leadsTo: [.appliedReceipt(id: "x")])
        case .appliedReceipt(_):
            PlaceholderScreen(route, leadsTo: [.inventory()])

        // MARK: Configuración: Screens/Settings/
        case .settings:
            PlaceholderScreen(route, leadsTo: [.people, .locations, .stores, .security, .unsavedChanges, .startScreen])
        case .people:
            PlaceholderScreen(route)
        case .locations:
            PlaceholderScreen(route)
        case .stores:
            PlaceholderScreen(route)
        case .security:
            PlaceholderScreen(route)

        // MARK: Built: Screens/Unsaved/, Screens/Start/
        case .unsavedChanges:
            UnsavedChangesScreen()
        case .startScreen:
            StartScreenSettings()
        }
    }
}
