import StokyAPI
import Testing
@testable import StokyCore

/// `stoky/src/__tests__/components/DashboardCards.test.tsx`, the rules in it.
struct HomeDashboardTests {
    @Test func outOfStockComesFirstAndTheLeastAfter() throws {
        let restock = HomeRestock(try overview([
            stockRow("Arroz", total: 1, minimum: 2), stockRow("Café", total: 0, minimum: nil),
            stockRow("Sal", total: 0.5, minimum: 1), stockRow("Té", total: 0, minimum: 1),
        ]), pending: [])
        #expect(restock.rows.map(\.id) == ["Café", "Té", "Sal", "Arroz"])
        #expect(restock.hidden == 0)
    }

    @Test func fiveAreShownAndTheRestCounted() throws {
        let restock = HomeRestock(try overview((0..<7).map { try stockRow("p\($0)", total: 0, minimum: 2) }), pending: [])
        #expect(restock.rows.map(\.id) == ["p0", "p1", "p2", "p3", "p4"])
        #expect(restock.hidden == 2)
    }

    @Test func theAmountIsADetailAndNothingIsNotAnAmount() throws {
        #expect(HomeRestock.amount(try stockRow("Arroz", total: 1, minimum: 2), inSpanish) == "Quedan 1 paquete (mínimo 2)")
        #expect(HomeRestock.amount(try stockRow("Arroz", total: 0, minimum: 2), inSpanish) == nil)
    }

    @Test func whatWaitsToBeSentCounts() throws {
        let rows = try overview([stockRow("Arroz", total: 1, minimum: 2), stockRow("Sal", total: 1, minimum: 2)])
        let used = queued("inventory.consumeStock", ["productId": "Sal", "quantity": 1, "unit": "paquete"])
        let bought = queued("inventory.addStock", ["productId": "Arroz", "quantity": 5, "unit": "paquete"])
        let restock = HomeRestock(rows, pending: [used, bought])
        #expect(restock.rows.map(\.id) == ["Sal"])
        #expect(restock.rows.map(\.totalStock) == [0])
    }

    @Test func whatIsPastItsDateComesFirst() throws {
        let expiry = HomeExpiry(expired: try captured(Procedures.Inventory.getExpiredItems),
                                expiring: try captured(Procedures.Inventory.getExpiringItems), pending: [])
        #expect(expiry.rows.map(\.days) == [-3, 2, 6])
        #expect(!expiry.hasMore)
    }

    @Test func eachGroupHasItsOwnFive() throws {
        let batch = try captured(Procedures.Inventory.getExpiringItems)[0]
        let many = (0..<6).map { number in
            var batch = batch
            batch.id = "b\(number)"
            return batch
        }
        let expiry = HomeExpiry(expired: try captured(Procedures.Inventory.getExpiredItems), expiring: many, pending: [])
        #expect(expiry.rows.count == 6)
        #expect(expiry.hasMore)
    }

    @Test func aBatchThatIsUsedUpLeavesAndOneInBothAnswersIsShownOnce() throws {
        let expired = try captured(Procedures.Inventory.getExpiredItems)
        let used = queued("inventory.consumeStock", ["productId": "p", "batchId": .string(expired[0].id), "quantity": 1, "unit": "l"])
        #expect(HomeExpiry(expired: expired, expiring: [], pending: [used]).rows.isEmpty)
        #expect(HomeExpiry(expired: expired, expiring: expired, pending: []).rows.map(\.days) == [-3])
    }
}
