import Foundation
import Observation

/// Every screen a signed-in person can be on, with what it needs to open.
nonisolated enum Route: Hashable, Sendable {
    // Inicio
    case dashboard
    case kitchen

    // Compra
    case shopping
    case shoppingLists
    case shoppingList(id: String)
    case prices
    case priceHistory(productId: String)

    // Inventario
    /// `restockOnly`: the web's `/inventory?filter=restock`.
    case inventory(restockOnly: Bool = false)
    case products
    case product(id: String)
    /// `pendingScan`: the id of the queued scan this product will settle.
    case newProduct(barcode: String? = nil, pendingScan: UUID? = nil)
    case adjustStock(productId: String)
    case stockHistory(productId: String)
    case scan
    case moveStock(StockMove)

    // Tickets
    case receipts
    /// `receiptId`: follow one already sent instead of asking for a photo.
    case uploadReceipt(receiptId: String? = nil)
    case reviewReceipt(id: String)
    case appliedReceipt(id: String)

    // Configuración
    case settings
    case people
    case locations
    case stores
    case security
    case unsavedChanges
    case startScreen
}

/// `/inventory/add` and `/inventory/consume`: one form, two modes.
nonisolated enum StockMove: Hashable, Sendable {
    case add, consume
}

/// Where one tab is. Screens find it in the environment; the way back is the
/// system's.
@Observable
final class Navigator {
    private(set) var root: Route
    var path: [Route]

    init(root: Route, path: [Route] = []) {
        self.root = root
        self.path = path
    }

    func push(_ route: Route) {
        // The second tap of a double tap.
        guard path.last != route else { return }
        path.append(route)
    }

    /// Puts `next` in the place of `route`, so that going back skips `route`:
    /// a sent receipt goes on to its review. Does nothing when the person has
    /// already gone somewhere else.
    func replace(_ route: Route, with next: Route) {
        if path.isEmpty {
            if root == route { root = next }
        } else if path.last == route {
            path[path.count - 1] = next
        }
    }
}
