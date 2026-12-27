import Foundation
import StokyAPI

/// One list (`src/app/(dashboard)/shopping/[id]/page.tsx` and
/// `src/components/shopping/ShoppingItem.tsx`): the server's rows, with what
/// has not been sent yet folded on.
public struct ShoppingListDetail {
    public let items: [Projected<ShoppingItem>]
    public let bought: Int

    public init(_ list: ShoppingList, pending: [QueuedOperation]) {
        items = Projection.items(list.items, ofList: list.id, pending: pending)
        bought = items.count { $0.row.isChecked }
    }

    /// What is opposite a row's name.
    public enum Mark {
        /// The server has no row to tick yet.
        case notSent
        case tick
        /// The same in words, for whoever may not tick.
        case bought, toBuy
    }

    /// - Parameter canWrite: false also while the role is not known.
    public static func mark(_ item: Projected<ShoppingItem>, canWrite: Bool) -> Mark {
        if item.addition != nil { return .notSent }
        if canWrite { return .tick }
        return item.row.isChecked ? .bought : .toBuy
    }

    /// Whether the amount and the shop are fields, or words.
    public static func isEditable(_ item: Projected<ShoppingItem>, canWrite: Bool) -> Bool {
        mark(item, canWrite: canWrite) == .tick
    }

    public static func name(_ item: Projected<ShoppingItem>, _ text: Quantity.Translate) -> String {
        item.row.product.name.isEmpty ? text("shopping.itemName", [:]) : item.row.product.name
    }

    /// The shops a row offers: the household's and, when those are not here
    /// (they are not kept for offline), the row's own.
    public static func stores(for item: Projected<ShoppingItem>, among stores: [Store]?) -> [Store] {
        let stores = stores ?? []
        guard let own = item.row.store, !stores.contains(where: { $0.id == own.id }) else { return stores }
        return [own] + stores
    }

    /// Where to buy it, in words. Nil when it names a shop that is not known here.
    public static func storeName(_ item: Projected<ShoppingItem>, among stores: [Store]?, _ text: Quantity.Translate) -> String? {
        guard let id = item.row.storeId else { return text("shopping.storeAnywhere", [:]) }
        return Self.stores(for: item, among: stores).first { $0.id == id }?.name
    }

    /// The unit of the add form once a product is chosen: the product's, unless
    /// the person has written another.
    public static func unit(_ typed: String, from old: PickedProduct?, to new: PickedProduct?) -> String {
        guard let new, typed.isEmpty || typed == old?.defaultUnit else { return typed }
        return new.defaultUnit
    }

    /// An amount as typed, with a comma or a point, as the server will keep it.
    /// Nil for what it would refuse: nothing, zero, less.
    public static func amount(_ typed: String) -> Double? {
        let text = typed.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let value = Double(text), value.isFinite else { return nil }
        let kept = (value * 1000).rounded() / 1000
        return kept > 0 ? kept : nil
    }
}

extension AccountSession {
    public func toggle(_ item: Projected<ShoppingItem>) {
        guard item.addition == nil else { return }
        setBought(item.id, named: item.row.product.name, !item.row.isChecked)
    }

    /// When the field is left. What is not an amount, or is the one there was,
    /// changes nothing, and the field goes back to showing the list's.
    public func setQuantity(_ typed: String, of item: Projected<ShoppingItem>) {
        guard let quantity = ShoppingListDetail.amount(typed), quantity != item.row.quantity else { return }
        // The unit goes too, null when it has none, so that the server can tell
        // the amount was decided about the row as it stands.
        update(item, UpdateShoppingItemInput(id: item.id, quantity: quantity, quantityUnit: .some(item.row.unit)))
    }

    /// - Parameter storeId: nil is "anywhere".
    public func setStore(_ storeId: String?, of item: Projected<ShoppingItem>) {
        guard storeId != item.row.storeId else { return }
        update(item, UpdateShoppingItemInput(id: item.id, storeId: .some(storeId)))
    }

    /// Said without an undo: the control shows the new answer and is the way
    /// back, but leaving a field is easy to do without noticing.
    private func update(_ item: Projected<ShoppingItem>, _ input: UpdateShoppingItemInput) {
        guard item.addition == nil else { return }
        let name: [String: JSONValue] = ["name": .string(item.row.product.name)]
        if write(Procedures.Shopping.updateItem, input, "shopping.itemUpdated", name, undo: false) != nil {
            notices.done(.web("shopping.itemUpdated", name))
        }
    }

    public func remove(_ item: Projected<ShoppingItem>) {
        let name: [String: JSONValue] = ["name": .string(item.row.product.name)]
        // One that was never sent is taken back by not sending it.
        if let addition = item.addition {
            notices.done(.web(cancel(addition) ? "offline.removedItem" : "offline.removeWhileSending", name))
        } else {
            write(Procedures.Shopping.removeItem, ByID(id: item.id), "offline.removedItem", name)
        }
    }

    /// Puts a product on a list.
    /// - Parameters:
    ///   - quantity: as typed; one when it is not an amount.
    ///   - unit: as typed; the product's when it is empty.
    /// - Returns: false when there is no room for it, which the banner says.
    public func addToShoppingList(_ listId: String, _ product: PickedProduct, quantity: String, unit: String) -> Bool {
        let unit = unit.trimmingCharacters(in: .whitespaces)
        return write(Procedures.Shopping.addItem,
                     AddShoppingItemInput(shoppingListId: listId, productId: product.id,
                                          quantity: ShoppingListDetail.amount(quantity) ?? 1,
                                          unit: unit.isEmpty ? product.defaultUnit : unit),
                     "offline.addedItem", ["name": .string(product.name)]) != nil
    }
}
