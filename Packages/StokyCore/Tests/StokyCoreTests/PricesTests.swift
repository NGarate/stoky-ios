import Foundation
import StokyAPI
import Testing
@testable import StokyCore

/// A record of the captured history, for `price` in all.
func priceRecord(_ store: String, _ price: Double, for quantity: Double = 1, on date: String = "2026-01-05T10:00:00.000Z",
                 unit: String = "unidad") throws -> PriceRecord {
    var record = try captured(Procedures.Price.getHistory)[0]
    (record.id, record.store.name, record.unit) = ("\(store) \(date)", store, unit)
    (record.price, record.quantity, record.unitPrice) = (price, quantity, price / quantity)
    record.recordedAt = try Date(date, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true))
    return record
}

/// `stoky/src/__tests__/components/BestPriceIndicator.test.tsx`
struct PricesTests {
    @Test func theBestIsTheCheapestByTheUnitNotByTheTotal() throws {
        let ranked = Prices.ranked([try priceRecord("Carrefour", 0.99), try priceRecord("Mercadona", 5.34, for: 6)])
        #expect(ranked.map(\.store.name) == ["Mercadona", "Carrefour"])
        #expect(Prices.perUnit(ranked[0], inSpanish) == "\(Money.unitPrice(0.89, "EUR")) por unidad")
    }

    @Test func aRowSaysItsLastPriceOrThatThereIsNone() throws {
        let products = try captured(Procedures.Price.getProductPrices)
        #expect(products.map { Prices.last(of: $0, inSpanish) } == [
            "No hay precios registrados", "\(Money.unitPrice(1.2, "EUR")) por l", "\(Money.unitPrice(2.8, "EUR")) por kg",
        ])
    }
}
