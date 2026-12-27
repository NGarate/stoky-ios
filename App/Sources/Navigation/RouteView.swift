import SwiftUI

/// Which view each route is.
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
            DashboardScreen()
        case .kitchen:
            KitchenScreen()

        // MARK: Compra: Screens/Shopping/
        case .shopping:
            ShoppingScreen()
        case .shoppingLists:
            ShoppingListsScreen()
        case .shoppingList(let id):
            ShoppingListScreen(id: id)
        case .prices:
            PricesScreen()
        case .priceHistory(let productId):
            PriceHistoryScreen(productId: productId)

        // MARK: Inventario: Screens/Inventory/
        case .inventory(let restockOnly):
            InventoryScreen(restockOnly: restockOnly)
        case .products:
            ProductsScreen()
        case .product(let id):
            ProductScreen(id: id)
        case .newProduct(let barcode, let pendingScan):
            NewProductScreen(barcode: barcode, pendingScan: pendingScan)
        case .adjustStock(let productId):
            AdjustStockScreen(productId: productId)
        case .stockHistory(let productId):
            StockHistoryScreen(productId: productId)
        case .scan:
            InventoryScanScreen()
        case .moveStock(let move):
            InventoryMoveScreen(move)

        // MARK: Tickets: Screens/Receipts/
        case .receipts:
            ReceiptsScreen()
        case .uploadReceipt(let receiptId):
            UploadReceiptScreen(receiptId: receiptId)
        case .reviewReceipt(let id):
            ReviewReceiptScreen(id: id)
        case .appliedReceipt(let id):
            AppliedReceiptScreen(id: id)

        // MARK: Configuración: Screens/Settings/
        case .settings:
            SettingsScreen()
        case .people:
            PeopleScreen()
        case .locations:
            LocationsScreen()
        case .stores:
            StoresScreen()
        case .security:
            SecurityScreen()

        // MARK: Screens/Unsaved/, Screens/Start/
        case .unsavedChanges:
            UnsavedChangesScreen()
        case .startScreen:
            StartScreenSettings()
        }
    }
}
