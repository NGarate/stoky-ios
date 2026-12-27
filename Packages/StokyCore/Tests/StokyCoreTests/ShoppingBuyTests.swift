import Foundation
import StokyAPI
import Testing
@testable import StokyCore

nonisolated private func keys(_ key: String, _: MessageFormat.Arguments) -> String { key }

@MainActor
struct ShoppingBuyTests {
    let phone = SignInPhone()
    /// Tomate, none left; Garbanzos, 4 and no minimum; Tomate again, on the
    /// automatic list; Leche entera, 3.5 of 2.5 and bought.
    let rows: [BuyListRow]

    init() throws { rows = try captured(Procedures.Shopping.getBuyList) }

    private func shown(_ session: AccountSession) -> ShoppingBuy {
        ShoppingBuy(rows, pending: session.queue.state.pending)
    }

    private func offline(role: String = "MEMBER") async throws -> AccountSession {
        let session = try await phone.session(role: role)
        for path in Procedures.queueable.keys { phone.server.answers[path] = .offline }
        return session
    }

    @Test func whatIsTickedIsInTheTrolley() {
        let shown = ShoppingBuy(rows, pending: [])
        #expect(shown.toBuy.map(\.row.name) == ["Tomate", "Garbanzos", "Tomate"])
        #expect(shown.trolley.map(\.row.name) == ["Leche entera"])
    }

    @Test func aTickMovesTheRowBeforeItIsSentAndHasNoUndo() async throws {
        let session = try await offline()
        session.toggle(shown(session).toBuy[0])
        #expect(shown(session).toBuy.map(\.row.name) == ["Garbanzos", "Tomate"])
        #expect(shown(session).trolley.map(\.row.name) == ["Tomate", "Leche entera"])
        #expect(session.notices.visible.isEmpty)
        #expect(session.queue.state.pending.map(\.labelKey) == ["offline.tickedOff"])

        // The trolley is the undo.
        session.toggle(shown(session).trolley[0])
        #expect(shown(session).toBuy.count == 3)
        #expect(session.queue.state.pending.map(\.labelKey) == ["offline.tickedOff", "offline.untickedOff"])
    }

    @Test func aRemovalNotSentYetIsNoLongerToBuy() async throws {
        let session = try await offline()
        session.write(Procedures.Shopping.removeItem, ByID(id: rows[1].id), "offline.removedItem", undo: false)
        #expect(shown(session).toBuy.map(\.row.name) == ["Tomate", "Tomate"])
    }

    @Test func anAmountNotSentYetLeavesTheRowWhereItWas() async throws {
        let session = try await offline()
        session.write(Procedures.Shopping.updateItem,
                      UpdateShoppingItemInput(id: rows[0].id, quantity: 4, quantityUnit: "kg"),
                      "shopping.itemUpdated", undo: false)
        let tomato = shown(session).toBuy[0]
        #expect(tomato.row.quantity == 4)
        #expect(tomato.isPending)
        #expect(ShoppingBuy.detail(tomato, keys) == "shopping.stockNone")
    }

    /// The server has no row by the change's id, so a tick on it would be refused and lost.
    @Test func anAdditionNotSentYetSaysSoAndCannotBeTicked() async throws {
        let session = try await offline()
        session.write(Procedures.Shopping.addItem, AddShoppingItemInput(shoppingListId: rows[0].listId, productId: "p"),
                      "offline.addedItem", ["name": "Huevos"], undo: false)
        let added = try #require(shown(session).toBuy.last)
        #expect(added.row.name == "Huevos")
        #expect(added.addition != nil)
        #expect(ShoppingBuy.detail(added, keys) == "shopping.notSentYet")
        session.toggle(added)
        #expect(session.queue.state.pending.count == 1)
    }

    @Test func theKitchenCannotTickButWhoeverIsNotKnownCan() async throws {
        let kitchen = try await offline(role: "KITCHEN")
        #expect(!kitchen.mayWrite(Procedures.Shopping.updateItem))
        kitchen.toggle(shown(kitchen).toBuy[0])
        #expect(kitchen.queue.state.pending.isEmpty)

        // The role never arrives in a shop with no signal.
        let other = SignInPhone()
        other.server.me = .offline
        let accounts = other.launch()
        await other.signIn(accounts)
        let unknown = try #require(accounts.active)
        #expect(unknown.me == nil)
        #expect(unknown.mayWrite(Procedures.Shopping.updateItem))
    }

    @Test func howMuchThereIsAtHomeIsASentence() {
        func detail(_ stock: Double, _ minimum: Double?, _ unit: String = "kg") -> String {
            let row = BuyListRow(id: "i", name: "x", quantity: 1, unit: unit, productId: "p", listId: "l",
                                 listName: "", stock: stock, minStock: minimum)
            return ShoppingBuy.detail(Projected(row: row)) { key, values in
                if key == "common.unitCount" { return "units of \(values["count"]!)" }
                return values["stock"].map { "\(key) \($0) \(values["minimum"]!) \(values["unit"]!)" } ?? key
            }
        }
        #expect(detail(0, nil) == "shopping.stockNone")
        #expect(detail(4, nil) == "shopping.stockUnknown")
        #expect(detail(0, 2) == "shopping.stockNone")
        #expect(detail(-1, 2) == "shopping.stockNone")
        #expect(detail(1.5, 2) == "shopping.stockOf 1.5 2.0 kg")
        // The unit goes with the minimum it follows.
        #expect(detail(1, 3, "unit") == "shopping.stockOf 1.0 3.0 units of 3")
    }

    @Test func addingGoesToTheOnlyListOrToTheLists() throws {
        let lists = try captured(Procedures.Shopping.list)
        #expect(ShoppingBuy.onlyList(of: [lists[2]]) == lists[2].id)
        #expect(ShoppingBuy.onlyList(of: lists) == nil)
        #expect(ShoppingBuy.onlyList(of: []) == nil)
        #expect(ShoppingBuy.onlyList(of: nil) == nil)
    }
}
