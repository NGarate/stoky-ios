import Foundation
import StokyAPI
import Testing
@testable import StokyCore

/// Ports `stock-ledger.test.ts`.
struct ProductsHistoryTests {
    private let entries: [StockEntry]

    init() throws { entries = try captured(Procedures.Inventory.getStockHistory).entries }

    private func ledger(_ quantities: [Double], now: Double) -> StockLedger {
        StockLedger(newestFirst: quantities.enumerated().map { index, quantity in
            var entry = entries[0]
            entry.id = "e\(index)"
            entry.quantity = quantity
            return entry
        }, totalNow: now)
    }

    @Test func itWalksBackFromWhatThereIsNow() {
        #expect(ledger([4, -1, 2], now: 5).lines.map(\.total) == [5, 1, 2])
        // Only the newest of a longer history: still exact.
        #expect(ledger([3, -2], now: 7).lines.map(\.total) == [7, 4])
        #expect(ledger([], now: 3).lines.isEmpty)
        // In doubles, 0.3 - 0.1 - 0.2 is not 0.
        #expect(ledger([0.1, 0.2, 0.3], now: 0.3).lines.map(\.total) == [0.3, 0.2, 0])
    }

    @Test func aChangeHasItsSignAndItsUnit() {
        let lines = StockLedger(newestFirst: entries, totalNow: 3.5).lines
        #expect(lines.map { $0.change { key, _ in key } } == ["+1 l", "+1 l", "-0.5 l", "+2 l"])
        #expect(lines.map(\.total) == [3.5, 2.5, 1.5, 2])
    }

    @Test func theChartIsASentenceToo() {
        let day: (Date) -> String = { Dates.day($0, .short, locale: Locale(identifier: "es_ES"), timeZone: .gmt) }
        let summary = StockLedger(newestFirst: entries, totalNow: 3.5).summary(unit: "l", { key, _ in key }, day: day)
        #expect(summary == ["from": "1 feb 2026", "to": "4 feb 2026", "low": "1.5", "high": "3.5 l"])
        #expect(ledger([], now: 0).summary(unit: "l", { key, _ in key }, day: day) == nil)
    }

    @Test func everyMovementHasAName() throws {
        for operation in [StockOperation.purchase, .consume, .adjust] {
            #expect(try catalogue(has: "products.history.op\(operation.rawValue)"))
        }
    }
}
