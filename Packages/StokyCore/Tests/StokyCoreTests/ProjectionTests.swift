import Foundation
import Testing
import StokyAPI
@testable import StokyCore

private func op(_ path: String, _ input: JSONValue, name: String? = nil) -> QueuedOperation {
    QueuedOperation(path: path, input: input, householdId: "h1", labelKey: "offline.change",
                    labelValues: name.map { ["name": .string($0)] } ?? [:])
}

/// `stoky/src/__tests__/unit/offline.project.test.ts`, case for case.
struct ShoppingProjectionTests {
    let items = ["Leche", "Café"].map(item)

    static func item(_ name: String) -> ShoppingItem {
        ShoppingItem(id: name, shoppingListId: "list-1", productId: "p-\(name)", quantity: 1, unit: "L", storeId: "s1",
                     product: Product(id: "p-\(name)", name: name, defaultUnit: "L", createdAt: .distantPast, updatedAt: .distantPast))
    }

    func project(_ pending: QueuedOperation...) -> [Projected<ShoppingItem>] {
        Projection.items(items, ofList: "list-1", pending: pending)
    }

    @Test func showsTheServersRowsWhenNothingWaits() {
        #expect(project() == items.map { Projected(row: $0) })
    }

    @Test func showsATickAndAnUntick() {
        let ticked = project(op("shopping.updateItem", ["id": "Leche", "isChecked": true]))
        #expect(ticked.map(\.row.isChecked) == [true, false])
        #expect(ticked.map(\.isPending) == [true, false])
        #expect(ticked.allSatisfy { $0.addition == nil })

        var bought = Self.item("Leche")
        bought.isChecked = true
        let unticked = Projection.items([bought], ofList: "list-1",
                                        pending: [op("shopping.updateItem", ["id": "Leche", "isChecked": false])])
        #expect(unticked[0].row.isChecked == false)
    }

    @Test func showsAShopChosenOrCleared() {
        let chosen = project(op("shopping.updateItem", ["id": "Leche", "storeId": "s2"]))[0]
        #expect(chosen.row.storeId == "s2" && chosen.isPending)
        let cleared = project(op("shopping.updateItem", ["id": "Leche", "storeId": nil]))[0]
        #expect(cleared.row.storeId == nil && cleared.isPending)
        #expect(project(op("shopping.updateItem", ["id": "Leche", "isChecked": true]))[0].row.storeId == "s1")
    }

    @Test func showsAQuantityChanged() {
        let row = project(op("shopping.updateItem", ["id": "Leche", "quantity": 3, "quantityUnit": "L"]))[0]
        #expect(row.row.quantity == 3 && row.isPending && !row.row.isChecked)
    }

    @Test func dropsARowWhoseRemovalWaits() {
        #expect(project(op("shopping.removeItem", ["id": "Café"])).map(\.id) == ["Leche"])
        #expect(project(op("shopping.updateItem", ["id": "Leche", "isChecked": true]),
                        op("shopping.removeItem", ["id": "Leche"])).map(\.id) == ["Café"])
    }

    @Test func showsAnAdditionUnderItsOwnIdAndName() throws {
        let added = op("shopping.addItem", ["shoppingListId": "list-1", "productId": "p-pan", "quantity": 2, "unit": "ud"],
                       name: "Pan de centeno")
        let tapped = op("shopping.addItem", ["shoppingListId": "list-1", "productId": "p-sal"])
        let rows = project(added, tapped)
        #expect(rows.map(\.id) == ["Leche", "Café", added.id.uuidString, tapped.id.uuidString])
        #expect(rows.map(\.addition) == [nil, nil, added.id, tapped.id])
        #expect(rows.map(\.isPending) == [false, false, true, true])
        #expect(rows[2].row.product.name == "Pan de centeno")
        #expect(rows.map(\.row.quantity) == [1, 1, 2, 1])
        #expect(rows[2].row.unit == "ud" && !rows[2].row.isChecked)
        #expect(rows[3].row.product.name == "", "none is invented")
    }

    @Test func anAdditionStaysOnItsList() {
        #expect(project(op("shopping.addItem", ["shoppingListId": "list-2", "productId": "p"])).count == 2)
    }

    @Test func theLastOfTwoChangesHolds() {
        #expect(!project(op("shopping.updateItem", ["id": "Leche", "isChecked": true]),
                         op("shopping.updateItem", ["id": "Leche", "isChecked": false]))[0].row.isChecked)
    }

    @Test func ignoresWhatIsNotItsOwn() {
        let rows = project(op("shopping.updateItem", ["id": "elsewhere", "isChecked": true]),
                           op("inventory.consumeStock", ["productId": "p-Leche", "quantity": 1]),
                           op("shopping.updateItem", ["id": "Leche"]))
        #expect(rows == items.map { Projected(row: $0) })
    }

    /// Compra: the same rules over the flat rows of every list.
    @Test func theBuyListFoldsTheSameWay() {
        let rows = ["a", "b"].map {
            BuyListRow(id: $0, name: $0, quantity: 1, unit: "L", productId: $0, listId: "l1", listName: "Casa", stock: 1, minStock: 2)
        }
        let added = op("shopping.addItem", ["shoppingListId": "l2", "productId": "p", "quantity": 2, "unit": "kg"], name: "Pan")
        let shown = Projection.buyList(rows, pending: [
            op("shopping.updateItem", ["id": "a", "isChecked": true, "quantity": 4]), op("shopping.removeItem", ["id": "b"]), added,
        ])
        #expect(shown.map(\.id) == ["a", added.id.uuidString])
        #expect(shown[0].row.isChecked && shown[0].row.quantity == 4 && shown[0].isPending && shown[0].addition == nil)
        #expect(shown[1].row == BuyListRow(id: added.id.uuidString, name: "Pan", quantity: 2, unit: "kg", productId: "p",
                                           listId: "l2", listName: "", stock: 0))
        #expect(shown[1].addition == added.id)
    }
}

struct StockProjectionTests {
    let totals: [String: Double] = ["milk": 6, "coffee": 2]

    func project(_ pending: QueuedOperation...) -> [String: Double] {
        Projection.stockTotals(totals, pending: pending)
    }

    func add(_ input: JSONValue) -> QueuedOperation { op("inventory.addStock", input) }
    func use(_ input: JSONValue) -> QueuedOperation { op("inventory.consumeStock", input) }

    @Test func leavesTheServersFiguresAlone() {
        #expect(project() == totals)
        #expect(project(op("shopping.addItem", ["productId": "milk", "quantity": 1])) == totals)
    }

    @Test func raisesForAPurchaseAndLowersForAUse() {
        #expect(project(add(["productId": "milk", "quantity": 2])) == ["milk": 8, "coffee": 2])
        #expect(project(use(["productId": "milk", "quantity": 2])) == ["milk": 4, "coffee": 2])
    }

    @Test func addsTwoUsesUp() {
        #expect(project(use(["productId": "milk", "quantity": 1]), use(["productId": "milk", "quantity": 1]))["milk"] == 4)
    }

    @Test func readsASignedQuantityAsItsAmount() {
        #expect(project(use(["productId": "milk", "quantity": -2]))["milk"] == 4)
    }

    @Test func startsAnUnknownProductAtZero() {
        #expect(project(add(["productId": "bread", "quantity": 1]))["bread"] == 1)
    }

    @Test func countsDozensInUnits() {
        let eggs = Projection.stockTotals(["eggs": 36], pending: [
            use(["productId": "eggs", "quantity": 1, "unit": "docena"]), use(["productId": "eggs", "quantity": 1, "unit": "unidad"]),
        ])
        #expect(eggs["eggs"] == 23)
    }

    @Test func leavesNoCrumb() {
        let oil = Projection.stockTotals(["oil": 0.3], pending: [
            use(["productId": "oil", "quantity": 0.1]), use(["productId": "oil", "quantity": 0.2]),
        ])
        #expect(oil["oil"] == 0)
    }

    @Test func canGoBelowZero() {
        #expect(project(use(["productId": "coffee", "quantity": 3]))["coffee"] == -1)
    }

    // MARK: What the lists already cover

    @Test func anUnsentAdditionIsOnTheList() {
        let put: (JSONValue) -> QueuedOperation = { op("shopping.addItem", $0) }
        let onList = Projection.onListQuantities(["p1": 2, "p2": 0.1], pending: [
            put(["productId": "p1", "quantity": 3, "unit": "L"]), put(["productId": "p2", "quantity": 0.2]),
            put(["productId": "p3"]), put(["productId": "p4", "quantity": 1, "unit": "docena"]),
            op("shopping.removeItem", ["productId": "p1", "quantity": 5]),
        ])
        #expect(onList == ["p1": 5, "p2": 0.3, "p3": 1, "p4": 12])
    }

    // MARK: Typed rows

    @Test func anOverviewRowMovesWithItsState() throws {
        var row = try #require(captured(Procedures.Inventory.getStockOverview).products.first)
        (row.id, row.minStock, row.totalStock, row.onListQuantity, row.isLowStock) = ("milk", 2, 2, 0, false)
        let shown = Projection.stock([row], pending: [
            use(["productId": "milk", "quantity": 1]), op("shopping.addItem", ["productId": "milk"]),
        ])[0]
        #expect(shown.totalStock == 1 && shown.onListQuantity == 1 && shown.isLowStock)
        #expect(!Stock.needsMoreOnList(total: shown.totalStock, onList: shown.onListQuantity, minStock: shown.minStock))
        #expect(Projection.stock([row], pending: []) == [row])
    }

    @Test func theProductsTotalMoves() {
        let milk = Product(id: "milk", name: "Leche", defaultUnit: "L", createdAt: .now, updatedAt: .now, totalStock: 6)
        #expect(Projection.totalStock(of: milk, pending: [use(["productId": "milk", "quantity": 1]),
                                                          use(["productId": "coffee", "quantity": 1])]) == 5)
        #expect(Projection.totalStock(of: milk, pending: []) == 6)
    }

    @Test func aBatchLosesWhatWasUsedOfIt() throws {
        var batch = try #require(captured(Procedures.Inventory.getExpiringItems).first)
        (batch.id, batch.quantity) = ("b1", 1.5)
        let one = use(["productId": "milk", "batchId": "b1", "quantity": 1])
        let other = use(["productId": "milk", "batchId": "b2", "quantity": 1])
        #expect(Projection.left(of: batch, pending: [one, other]) == 0.5)
        #expect(Projection.left(of: batch, pending: [one, one]) == 0)
    }
}
