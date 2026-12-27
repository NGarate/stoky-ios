import Foundation
import StokyAPI

/// A row with the unsent changes folded on.
public struct Projected<Row: Identifiable & Sendable>: Identifiable, Sendable where Row.ID == String {
    public var row: Row
    /// An unsent change is behind what is shown. Not a badge: the web draws none.
    public var isPending = false
    /// Set when the row *is* an unsent addition ("Sin enviar todavía"): the id
    /// to `cancel` in the queue. The server does not know the row, so it cannot
    /// be ticked, edited or removed.
    public var addition: UUID?

    public var id: String { row.id }
}

extension Projected: Equatable where Row: Equatable {}

/// `stoky/src/lib/offline/project.ts`: what a screen shows is the server's
/// answer with the queue folded on, each time it is drawn. Written into the
/// cache instead, it would be a second copy of the same intention, free to
/// drift. It is also what stops a double count: a tap that looks lost is made
/// again, under a new key.
public enum Projection {
    // MARK: Shopping

    /// One list's items (`shopping.getById`).
    public static func items(_ items: [ShoppingItem], ofList listId: String,
                             pending: [QueuedOperation]) -> [Projected<ShoppingItem>] {
        fold(items, pending, listId: listId) { row, input in
            var changed = false
            if let isChecked = input["isChecked"]?.boolValue { (row.isChecked, changed) = (isChecked, true) }
            if let quantity = input["quantity"]?.numberValue { (row.quantity, changed) = (quantity, true) }
            // `null` is a choice, "anywhere".
            if let storeId = input["storeId"] { (row.storeId, changed) = (storeId.stringValue, true) }
            return changed
        } added: { op, id, name in
            let productId = op.input["productId"]?.stringValue ?? ""
            let unit = op.input["unit"]?.stringValue
            return ShoppingItem(
                id: id, shoppingListId: listId, productId: productId,
                quantity: op.input["quantity"]?.numberValue ?? 1, unit: unit,
                storeId: op.input["storeId"]?.stringValue,
                product: Product(id: productId, name: name, defaultUnit: unit ?? "",
                                 createdAt: op.createdAt, updatedAt: op.createdAt))
        }
    }

    /// Every list's items (`shopping.getBuyList`). An addition has no name for
    /// its list, no minimum, and a stock of zero that means nothing.
    public static func buyList(_ rows: [BuyListRow], pending: [QueuedOperation]) -> [Projected<BuyListRow>] {
        fold(rows, pending, listId: nil) { row, input in
            var changed = input["storeId"] != nil
            if let isChecked = input["isChecked"]?.boolValue { (row.isChecked, changed) = (isChecked, true) }
            if let quantity = input["quantity"]?.numberValue { (row.quantity, changed) = (quantity, true) }
            return changed
        } added: { op, id, name in
            BuyListRow(id: id, name: name, quantity: op.input["quantity"]?.numberValue ?? 1,
                       unit: op.input["unit"]?.stringValue ?? "", productId: op.input["productId"]?.stringValue ?? "",
                       listId: op.input["shoppingListId"]?.stringValue ?? "", listName: "", stock: 0)
        }
    }

    private static func fold<Row: Identifiable & Sendable>(
        _ rows: [Row], _ pending: [QueuedOperation], listId: String?,
        update: (inout Row, JSONValue) -> Bool,
        added: (QueuedOperation, _ id: String, _ name: String) -> Row
    ) -> [Projected<Row>] where Row.ID == String {
        var projected = rows.map { Projected(row: $0) }
        for op in pending {
            let index = projected.firstIndex { $0.id == op.input["id"]?.stringValue }
            switch op.path {
            case Procedures.Shopping.updateItem.path:
                if let index, update(&projected[index].row, op.input) { projected[index].isPending = true }
            case Procedures.Shopping.removeItem.path:
                if let index { projected.remove(at: index) }
            case Procedures.Shopping.addItem.path where listId == nil || op.input["shoppingListId"]?.stringValue == listId:
                // The input has no name, the server joins it; the label does.
                let row = added(op, op.id.uuidString, op.labelValues["name"]?.stringValue ?? "")
                projected.append(Projected(row: row, isPending: true, addition: op.id))
            default: continue
            }
        }
        return projected
    }

    // MARK: Stock

    /// Stock by product id. It can go below zero, because that is what was
    /// asked for: hiding it would hide what reconciling is there to settle.
    public static func stockTotals(_ totals: [String: Double], pending: [QueuedOperation]) -> [String: Double] {
        var result = totals
        for op in pending {
            guard let productId = op.input["productId"]?.stringValue,
                  // The server takes either sign, and means the amount.
                  let amount = op.input["quantity"]?.numberValue.map(abs) else { continue }
            switch op.path {
            case Procedures.Inventory.addStock.path:
                result[productId] = sum(result[productId], canonical(amount, op.input))
            case Procedures.Inventory.consumeStock.path:
                result[productId] = sum(result[productId], -canonical(amount, op.input))
            default: continue
            }
        }
        return result
    }

    /// What the lists already ask for, by product id, so that "Añadir a la
    /// lista" goes out when it is tapped and is not tapped again. A removal is
    /// not taken off: it carries no product.
    public static func onListQuantities(_ quantities: [String: Double], pending: [QueuedOperation]) -> [String: Double] {
        var result = quantities
        for op in pending where op.path == Procedures.Shopping.addItem.path {
            guard let productId = op.input["productId"]?.stringValue else { continue }
            result[productId] = sum(result[productId], canonical(op.input["quantity"]?.numberValue ?? 1, op.input))
        }
        return result
    }

    /// The rows of `getStockOverview`: the total, what is on the lists, and
    /// whether that is still low.
    public static func stock(_ rows: [StockOverviewRow], pending: [QueuedOperation]) -> [StockOverviewRow] {
        let totals = stockTotals(Dictionary(rows.map { ($0.id, $0.totalStock) }) { first, _ in first }, pending: pending)
        let onList = onListQuantities(Dictionary(rows.map { ($0.id, $0.onListQuantity) }) { first, _ in first }, pending: pending)
        return rows.map { row in
            var row = row
            row.totalStock = totals[row.id] ?? row.totalStock
            row.onListQuantity = onList[row.id] ?? row.onListQuantity
            row.isLowStock = Stock.isLow(total: row.totalStock, minStock: row.minStock)
            return row
        }
    }

    /// The number between the stepper's buttons (`product.getById`).
    public static func totalStock(of product: Product, pending: [QueuedOperation]) -> Double {
        stockTotals([product.id: product.totalStock ?? 0], pending: pending)[product.id] ?? 0
    }

    /// What is left of a batch on the kitchen's "Usar ya" (`batchLeft` in
    /// `kitchen/page.tsx`).
    public static func left(of batch: DatedBatch, pending: [QueuedOperation]) -> Double {
        pending.reduce(batch.quantity) { left, op in
            guard op.path == Procedures.Inventory.consumeStock.path,
                  op.input["batchId"]?.stringValue == batch.id else { return left }
            return max(0, sum(left, -(op.input["quantity"]?.numberValue ?? 0)))
        }
    }

    private static func canonical(_ quantity: Double, _ input: JSONValue) -> Double {
        Units.canonicalCount(quantity: quantity, unit: input["unit"]?.stringValue ?? "").quantity
    }

    /// The web adds decimals. These are doubles, so 0.3 − 0.1 − 0.2 leaves a
    /// crumb that reads as stock; the columns hold three places.
    private static func sum(_ total: Double?, _ amount: Double) -> Double {
        (((total ?? 0) + amount) * 1_000_000).rounded() / 1_000_000
    }
}

private extension JSONValue {
    var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }
}
