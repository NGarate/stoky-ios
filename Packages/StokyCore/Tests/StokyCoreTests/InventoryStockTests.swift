import Foundation
import StokyAPI
import Testing
@testable import StokyCore

@MainActor
struct InventoryStockTests {
    private func pending(_ write: (AccountSession) -> Void) async throws -> [QueuedOperation] {
        let phone = SignInPhone()
        let session = try await phone.session()
        phone.server.answers = ["inventory.consumeStock": .offline]
        write(session)
        return session.queue.state.pending
    }

    // MARK: The question (`InventoryFilter.test.tsx`)

    @Test func theRestockFilterAsksWhatInicioAsked() throws {
        var question = InventoryQuestion(restockOnly: true)
        #expect(try Procedures.Inventory.getStockOverview.cacheKey(question.input)
            == Procedures.Inventory.getStockOverview.cacheKey(StockOverviewInput(needsRestock: true)))
        question.search(for: "leche")
        #expect(question.input.needsRestock == true)
        #expect(InventoryQuestion(restockOnly: false).input.needsRestock == nil)
    }

    @Test func aSearchIsTrimmedAndAnEmptyOneIsNotSent() {
        var question = InventoryQuestion(restockOnly: false)
        question.search(for: "  leche ")
        #expect(question.input.search == "leche")
        question.search(for: "   ")
        #expect(question.input.search == nil)
    }

    @Test func askingForSomethingElseGoesBackToTheFirstPage() {
        var question = InventoryQuestion(restockOnly: false)
        question.page = 4
        #expect(question.input.page == 4)
        question.search(for: "pan")
        #expect(question.input.page == 1)
        question.page = 4
        question.order = .stockHigh
        #expect(question.input.page == 1)
    }

    @Test(arguments: zip(InventoryOrder.allCases, ["name asc", "name desc", "stock asc", "stock desc"]))
    func theFourOrders(_ order: InventoryOrder, _ expected: String) {
        var question = InventoryQuestion(restockOnly: false)
        question.order = order
        #expect("\(question.input.sort) \(question.input.direction)" == expected)
    }

    // MARK: The rows

    /// Garbanzos, 4 with no minimum; Leche, 3.5 of 2.5; Tomate, none of 1.
    @Test func aRowOutOfStockIsDangerWhateverItsMinimum() async throws {
        let answer = try captured(Procedures.Inventory.getStockOverview)
        let question = InventoryQuestion(restockOnly: false)
        #expect(InventoryPage(answer, to: question, pending: []).rows.map(\.state) == [.ok, .ok, .empty])

        let changes = try await pending { session in
            session.consume(answer.products[0].id, 4)
            session.consume(answer.products[1].id, 1.5)
        }
        let shown = InventoryPage(answer, to: question, pending: changes)
        #expect(shown.rows.map(\.totalStock) == [0, 2, 0])
        #expect(shown.rows.map(\.state) == [.empty, .low, .empty])
        #expect(shown.empty == nil)
    }

    @Test func eachEmptyListSaysWhy() throws {
        var answer = try captured(Procedures.Inventory.getStockOverview)
        (answer.products, answer.total, answer.pageCount) = ([], 0, 0)
        func why(_ restockOnly: Bool, _ search: String = "") -> InventoryPage.Empty? {
            var question = InventoryQuestion(restockOnly: restockOnly)
            question.search(for: search)
            return InventoryPage(answer, to: question, pending: []).empty
        }
        #expect(why(false) == .noProducts)
        #expect(why(true) == .nothingToRestock)
        #expect(why(false, "pan") == .noMatch("pan"))
        #expect(why(true, "pan") == .noMatch("pan"))
        (answer.total, answer.pageCount, answer.page) = (41, 3, 4)
        #expect(why(false, "pan") == .pastEnd(3))
        #expect(why(false) == .pastEnd(3))
    }

    // MARK: What goes off (`ExpiringItems.test.tsx`)

    @Test func eachGroupShowsFiveAndCountsTheRest() throws {
        let one = try #require(captured(Procedures.Inventory.getExpiredItems).first)
        let seven = (0..<7).map { index in
            var batch = one
            batch.id = "b\(index)"
            return batch
        }
        let expiry = InventoryExpiry(expired: seven, expiring: [one], pending: [])
        #expect(expiry.expired.shown.map(\.id) == ["b0", "b1", "b2", "b3", "b4"])
        #expect(expiry.expired.count == 7)
        #expect(expiry.expired.more == 2)
        #expect(expiry.expiring.more == 0)
    }

    @Test func theDaysOfAnExpiredBatchAreNegative() throws {
        #expect(try captured(Procedures.Inventory.getExpiredItems).map(InventoryExpiry.days) == [-3])
        #expect(try captured(Procedures.Inventory.getExpiringItems).map(InventoryExpiry.days).first == 2)
    }

    @Test func aBatchUsedUpButNotSentIsGone() async throws {
        let batches = try captured(Procedures.Inventory.getExpiringItems)
        let changes = try await pending { session in
            session.write(Procedures.Inventory.consumeStock,
                          ConsumeStockInput(productId: batches[0].productId, quantity: 1.5, unit: "l", batchId: batches[0].id),
                          "offline.usedUp", undo: false)
        }
        let expiring = InventoryExpiry(expired: [], expiring: batches, pending: changes).expiring
        #expect(expiring.shown.map(\.id) == batches.dropFirst().map(\.id))
        #expect(expiring.count == batches.count - 1)
    }
}
