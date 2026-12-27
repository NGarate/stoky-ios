import StokyAPI

/// Cocina: `stoky/src/app/(dashboard)/kitchen/page.tsx`.
public struct HomeKitchen {
    /// Every row of this answer is low, so the screen does not work it out again.
    public static let lowStock = StockOverviewInput(lowStock: true, limit: 100)

    /// "Usar ya".
    public let urgent: [DatedBatch]
    /// "Esta semana".
    public let later: [DatedBatch]

    public init(_ batches: [DatedBatch]) {
        urgent = batches.filter { ($0.daysUntilExpiry ?? 0) <= Expiry.soonDays }
        later = batches.filter { ($0.daysUntilExpiry ?? 0) > Expiry.soonDays }
    }

    /// "Quedan 3 unidades", in a card that already says of what.
    public static func left(_ quantity: Double, _ unit: String, _ text: Quantity.Translate) -> String {
        text("kitchen.batchLeft", ["quantity": quantity, "unit": Quantity.unit(unit, count: quantity, text)])
    }

    /// "1 de 2 kg".
    public static func stock(_ row: StockOverviewRow, _ text: Quantity.Translate) -> String {
        let minimum = row.minStock ?? 0
        return text("kitchen.leftOf", ["stock": max(0, row.totalStock), "minimum": minimum,
                                       "unit": Quantity.unit(row.defaultUnit, count: minimum, text)])
    }

    /// "Ya en la lista: 2 kg", in place of the button. Nil while more is needed.
    /// - Parameter row: with the queue folded on (`Projection.stock`).
    public static func onList(_ row: StockOverviewRow, _ text: Quantity.Translate) -> String? {
        let onList = row.onListQuantity
        if Stock.needsMoreOnList(total: row.totalStock, onList: onList, minStock: row.minStock) { return nil }
        return text("kitchen.onList", ["quantity": onList, "unit": Quantity.unit(row.defaultUnit, count: onList, text)])
    }
}

extension AccountSession {
    /// "He usado 1": one unit of that batch, while a whole one is left.
    /// - Parameter batch: as the server sent it. What is queued is taken off
    ///   here, at the tap, because two may come before the screen is redrawn.
    public func useOne(_ batch: DatedBatch) {
        guard Projection.left(of: batch, pending: queue.state.pending) >= 1 else { return }
        write(Procedures.Inventory.consumeStock,
              ConsumeStockInput(productId: batch.productId, quantity: 1, unit: batch.unit, batchId: batch.id),
              "offline.usedUp", ["quantity": 1, "unit": .string(batch.unit), "name": .string(batch.product.name)])
    }
}

/// "Añadir a la lista": on the newest open list or, when there is none, on one
/// that the first tap creates. The taps that come meanwhile wait for that list,
/// or each would create its own.
@MainActor
public final class HomeKitchenList {
    public typealias Lists = Loader<ShoppingListQuery, [ShoppingList]>

    /// Not nil while the first list is being found or created.
    private var waiting: [StockOverviewRow]?
    /// The list created, until `lists` has heard of it.
    private var createdId: String?

    public init() {}

    /// - Parameter name: `kitchen.listName`.
    public func add(_ product: StockOverviewRow, to lists: Lists, creating name: String, in session: AccountSession) {
        if let target = lists.value?.first?.id ?? createdId {
            write(product, on: target, in: session)
        } else if waiting != nil {
            waiting?.append(product)
        } else {
            waiting = [product]
            Task { await start(lists, name, session) }
        }
    }

    private func start(_ lists: Lists, _ name: String, _ session: AccountSession) async {
        let target = await findOrCreate(lists, name, session)
        let taps = waiting ?? []
        waiting = nil
        guard let target else {
            let failure = Phrase.web("kitchen.listCreateFailed")
            // One is enough however many times it is tried.
            if !session.notices.visible.contains(where: { $0.phrase == failure }) { session.notices.failed(failure) }
            return
        }
        for product in taps { write(product, on: target, in: session) }
        guard createdId != nil else { return }
        session.reads.serverChanged()
        // From here on `lists` answers, and this one may be deleted.
        if await isUpToDate(lists) { createdId = nil }
    }

    private func findOrCreate(_ lists: Lists, _ name: String, _ session: AccountSession) async -> String? {
        // Not known, minutes old, or a creation whose answer was lost: "there is
        // none" has to be true now, or this makes a second one.
        guard await isUpToDate(lists) else { return nil }
        if let newest = lists.value?.first { return newest.id }
        do {
            createdId = try await session.client.call(Procedures.Shopping.create, CreateShoppingListInput(name: name)).id
        } catch {
            session.report(error)
        }
        return createdId
    }

    /// Asks again. False when there was no answer.
    private func isUpToDate(_ lists: Lists) async -> Bool {
        // A change that lands meanwhile replaces the question that was waited for.
        repeat { await lists.refresh() } while lists.isFetching
        return lists.value != nil && !lists.couldNotRefresh
    }

    private func write(_ product: StockOverviewRow, on listId: String, in session: AccountSession) {
        session.write(Procedures.Shopping.addItem,
                      AddShoppingItemInput(shoppingListId: listId, productId: product.id, quantity: 1, unit: product.defaultUnit),
                      "offline.addedItem", ["name": .string(product.name)])
    }
}
