import Foundation
import StokyAPI
import Testing
@testable import StokyCore

nonisolated private func keys(_ key: String, _: MessageFormat.Arguments) -> String { key }

/// The web's `ShoppingItem.test.tsx`, for what is not drawing.
@MainActor
struct ShoppingListDetailTests {
    let phone = SignInPhone()
    /// Tomate, 1.5 kg, with a shop; Garbanzos, one, without a unit; Leche entera, 2 l, bought.
    let list: ShoppingList

    init() throws { list = try captured(Procedures.Shopping.getById) }

    private func shown(_ session: AccountSession) -> ShoppingListDetail {
        ShoppingListDetail(list, pending: session.queue.state.pending)
    }

    private func offline(role: String = "MEMBER") async throws -> AccountSession {
        let session = try await phone.session(role: role)
        for path in Procedures.queueable.keys { phone.server.answers[path] = .offline }
        return session
    }

    private func add(_ session: AccountSession, quantity: String = "2", unit: String = "") -> Bool {
        session.addToShoppingList(list.id, product("Huevos", "unit"), quantity: quantity, unit: unit)
    }

    private func product(_ name: String, _ unit: String) -> PickedProduct {
        PickedProduct(Product(id: name, name: name, defaultUnit: unit, createdAt: .now, updatedAt: .now))
    }

    // MARK: Ticking

    @Test func aTickShowsBeforeItIsSentAndSaysNothing() async throws {
        let session = try await offline()
        #expect(shown(session).bought == 1)
        session.toggle(shown(session).items[0])
        #expect(shown(session).bought == 2)
        #expect(session.notices.visible.isEmpty)
        #expect(session.queue.state.pending.last?.input["isChecked"] == .bool(true))
        session.toggle(shown(session).items[0])
        #expect(shown(session).bought == 1)
        #expect(session.queue.state.pending.last?.input["isChecked"] == .bool(false))
    }

    @Test func whoMayNotTickIsToldWhetherItIsBought() async throws {
        let session = try await offline()
        #expect(add(session))
        let items = shown(session).items
        #expect(items.map { ShoppingListDetail.mark($0, canWrite: true) } == [.tick, .tick, .tick, .notSent])
        #expect(items.map { ShoppingListDetail.mark($0, canWrite: false) } == [.toBuy, .toBuy, .bought, .notSent])
        #expect(items.map { ShoppingListDetail.isEditable($0, canWrite: true) } == [true, true, true, false])
        #expect(items.allSatisfy { !ShoppingListDetail.isEditable($0, canWrite: false) })
    }

    // MARK: The amount

    @Test func anAmountGoesWithTheRowsUnitAndIsConfirmed() async throws {
        let session = try await offline()
        session.setQuantity("2,5", of: shown(session).items[0])
        let sent = try #require(session.queue.state.pending.first)
        #expect(sent.path == "shopping.updateItem")
        #expect(sent.input["quantity"] == .number(2.5))
        #expect(sent.input["quantityUnit"] == .string("kg"))
        #expect(shown(session).items[0].row.quantity == 2.5)
        #expect(shown(session).items[0].isPending)
        #expect(session.notices.visible.first?.phrase == .web("shopping.itemUpdated", ["name": "Tomate"]))
        #expect(session.notices.visible.first?.canUndo == false)
    }

    /// Left out, the server answers 400.
    @Test func aRowWithoutAUnitSendsItAsNull() async throws {
        let session = try await offline()
        session.setQuantity("3", of: shown(session).items[1])
        #expect(session.queue.state.pending.first?.input["quantityUnit"] == .null)
    }

    @Test(arguments: ["0", "-1", "", "dos", "0.0004", "1.5", "1,50"])
    func anAmountThatIsNotOneOrIsTheSameSendsNothing(_ typed: String) async throws {
        let session = try await offline()
        session.setQuantity(typed, of: shown(session).items[0])
        #expect(session.queue.state.pending.isEmpty)
        #expect(session.notices.visible.isEmpty)
    }

    // MARK: The shop

    @Test func aShopIsChosenAndAnywhereIsNull() async throws {
        let session = try await offline()
        let tomato = shown(session).items[0]
        let store = try #require(tomato.row.storeId)
        session.setStore(store, of: tomato)
        #expect(session.queue.state.pending.isEmpty)

        session.setStore(nil, of: tomato)
        #expect(session.queue.state.pending.first?.input["storeId"] == .null)
        #expect(session.queue.state.pending.first?.input["quantity"] == nil)
        #expect(shown(session).items[0].row.storeId == nil)
        #expect(session.notices.visible.first?.phrase == .web("shopping.itemUpdated", ["name": "Tomate"]))
    }

    @Test func aRowKnowsItsShopWithoutTheHouseholds() async throws {
        let tomato = ShoppingListDetail(list, pending: []).items[0]
        let own = try #require(tomato.row.store)
        #expect(ShoppingListDetail.stores(for: tomato, among: nil) == [own])
        #expect(ShoppingListDetail.stores(for: tomato, among: [own]) == [own])
        #expect(ShoppingListDetail.storeName(tomato, among: nil, keys) == own.name)

        // Changed and not sent yet: the row still carries the shop it had.
        let session = try await offline()
        session.setStore("other", of: tomato)
        let changed = shown(session).items[0]
        #expect(ShoppingListDetail.storeName(changed, among: nil, keys) == nil)
        var other = own
        (other.id, other.name) = ("other", "Lidl")
        #expect(ShoppingListDetail.storeName(changed, among: [own, other], keys) == "Lidl")
        session.setStore(nil, of: changed)
        #expect(ShoppingListDetail.storeName(shown(session).items[0], among: nil, keys) == "shopping.storeAnywhere")
    }

    // MARK: Removing

    @Test func aRemovalWaitsForItsUndo() async throws {
        let session = try await phone.session()
        session.remove(shown(session).items[0])
        #expect(shown(session).items.map(\.row.product.name) == ["Garbanzos", "Leche entera"])
        await settle()
        #expect(phone.server.changes.isEmpty)
        #expect(session.notices.visible.first?.canUndo == true)
        session.notices.undo(try #require(session.notices.visible.first?.id))
        #expect(shown(session).items.count == 3)
        #expect(session.queue.state.pending.isEmpty)
    }

    // MARK: Adding

    @Test func anAdditionShowsAtOnceWithItsUndo() async throws {
        let session = try await offline()
        #expect(add(session, quantity: "1,5", unit: " kg "))
        let sent = try #require(session.queue.state.pending.first)
        #expect(sent.path == "shopping.addItem")
        #expect(sent.input["shoppingListId"] == .string(list.id))
        #expect(sent.input["quantity"] == .number(1.5))
        #expect(sent.input["unit"] == .string("kg"))
        #expect(shown(session).items.last?.row.product.name == "Huevos")
        #expect(session.notices.visible.first?.phrase == .web("offline.addedItem", ["name": "Huevos"]))
        #expect(session.notices.visible.first?.canUndo == true)
    }

    @Test func anEmptyAmountIsOneAndAnEmptyUnitTheProducts() async throws {
        let session = try await offline()
        #expect(add(session, quantity: ""))
        #expect(session.queue.state.pending.first?.input["quantity"] == .number(1))
        #expect(session.queue.state.pending.first?.input["unit"] == .string("unit"))
    }

    @Test func theUnitFollowsTheProductUntilAnotherIsWritten() {
        let (tomato, milk) = (product("Tomate", "kg"), product("Leche", "L"))
        #expect(ShoppingListDetail.unit("", from: nil, to: tomato) == "kg")
        #expect(ShoppingListDetail.unit("kg", from: tomato, to: milk) == "L")
        #expect(ShoppingListDetail.unit("caja", from: tomato, to: milk) == "caja")
        #expect(ShoppingListDetail.unit("kg", from: tomato, to: nil) == "kg")
    }

    /// D88: it may write down what is needed, and nothing else here.
    @Test func theKitchenAddsAndChangesNothing() async throws {
        let session = try await offline(role: "KITCHEN")
        #expect(add(session))
        let tomato = shown(session).items[0]
        session.toggle(tomato)
        session.setQuantity("9", of: tomato)
        session.setStore(nil, of: tomato)
        session.remove(tomato)
        #expect(session.queue.state.pending.map(\.path) == ["shopping.addItem"])
        #expect(session.notices.visible.count == 1)
    }

    /// Its id is the queued change's, which the server would refuse as a row
    /// that does not exist.
    @Test func anAdditionNotSentYetIsOnlyTakenBack() async throws {
        let session = try await offline()
        #expect(add(session))
        let eggs = try #require(shown(session).items.last)
        session.toggle(eggs)
        session.setQuantity("9", of: eggs)
        session.setStore("s", of: eggs)
        #expect(session.queue.state.pending.map(\.path) == ["shopping.addItem"])

        session.remove(eggs)
        #expect(session.queue.state.pending.isEmpty)
        #expect(shown(session).items.count == 3)
        #expect(session.notices.visible.first?.phrase == .web("offline.removedItem", ["name": "Huevos"]))
        #expect(session.notices.visible.first?.canUndo == false)
    }

    @Test func anAdditionOnItsWayCannotBeTakenBack() async throws {
        let session = try await phone.session()
        let gate = Gate()
        phone.server.gate = gate
        #expect(add(session))
        // Past its undo, so it is being sent.
        await phone.clock.advance(31)
        let eggs = try #require(shown(session).items.last)
        #expect(eggs.addition != nil)
        session.remove(eggs)
        #expect(session.notices.visible.first?.phrase == .web("offline.removeWhileSending", ["name": "Huevos"]))
        #expect(phone.server.calls(to: "shopping.removeItem").isEmpty)
        gate.open()
    }

    @Test func aProductWithoutANameIsNotAnEmptyRow() {
        var item = ShoppingListDetail(list, pending: []).items[0]
        #expect(ShoppingListDetail.name(item, keys) == "Tomate")
        item.row.product.name = ""
        #expect(ShoppingListDetail.name(item, keys) == "shopping.itemName")
    }
}
