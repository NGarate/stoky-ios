import Foundation
import StokyAPI
import Testing
@testable import StokyCore

/// `stoky/src/__tests__/components/PriceChart.test.tsx`, the rules in it.
struct PricesChartTests {
    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    @Test func aDayIsOneRowWithThePriceAtEachShop() throws {
        let chart = PricesChart([
            try priceRecord("Mercadona", 1.19), try priceRecord("Carrefour", 7.5, for: 6, on: "2026-01-05T18:00:00.000Z"),
            try priceRecord("Mercadona", 1.09, on: "2026-02-10T00:00:00.000Z"),
        ], calendar: utc)
        #expect(chart.days.map(\.prices) == [["Mercadona": 1.19, "Carrefour": 1.25], ["Mercadona": 1.09]])
        #expect(chart.stores == ["Mercadona", "Carrefour"])
        #expect(chart.points.map(\.price) == [1.19, 1.25, 1.09])
        #expect(Set(chart.points.map(\.id)).count == 3)
        #expect(chart.currency == "EUR")
    }

    @Test func theFifthShopIsOnlyInTheTable() throws {
        let chart = PricesChart(try ["A", "B", "C", "D", "E"].enumerated().map { index, store in
            try priceRecord(store, 1, on: "2026-01-0\(index + 1)T00:00:00.000Z")
        }, calendar: utc)
        #expect(chart.series == ["A", "B", "C", "D"])
        #expect(chart.points.map(\.store) == ["A", "B", "C", "D"])
        #expect(chart.stores.count == 5 && chart.days.count == 5)
    }

    @Test func withoutPricesThereIsNothingToDraw() {
        let chart = PricesChart([])
        #expect(chart.days.isEmpty && chart.series.isEmpty)
    }
}

/// `stoky/src/__tests__/components/StoreComparison.test.tsx`, the rules in it.
struct PricesComparisonTests {
    @Test func theCheapestIsFirstAndTheOthersSayHowMuchDearer() throws {
        let comparison = PricesComparison([
            try priceRecord("Carrefour", 0.99), try priceRecord("Lidl", 0.89), try priceRecord("Mercadona", 5.34, for: 6),
            try priceRecord("Dia", 1.5),
        ])
        #expect(comparison.shops.map(\.record.store.name) == ["Lidl", "Mercadona", "Carrefour", "Dia"])
        #expect(comparison.shops.map(\.isBest) == [true, false, false, false])
        #expect(comparison.shops.map(\.premium) == [nil, 0, 11, 69])
        #expect(comparison.dearest == 1.5)
    }

    @Test func theTotalIsSaidOnlyWhenItWasNotForOne() throws {
        let date = Dates.day(try priceRecord("x", 1).recordedAt, .short)
        let shops = PricesComparison([try priceRecord("Mercadona", 5.34, for: 6), try priceRecord("Carrefour", 0.99)]).shops
        #expect(PricesComparison.detail(shops[0], inSpanish) == "\(Money.text(5.34, "EUR")) por 6 unidades · Visto el \(date)")
        #expect(PricesComparison.detail(shops[1], inSpanish) == "11% más caro que el mejor · Visto el \(date)")
    }

    @Test func theAverageIsOfTheUnitPrices() throws {
        let comparison = PricesComparison([try priceRecord("A", 1), try priceRecord("B", 6, for: 2)])
        #expect(comparison.summary(inSpanish) == "Media \(Money.unitPrice(2, "EUR")) en 2 tiendas")
    }

    /// The server takes a price of zero, and nothing is a percentage of that.
    @Test func somethingFreeIsNotDividedBy() throws {
        let comparison = PricesComparison([try priceRecord("Regalo", 0), try priceRecord("Lidl", 2)])
        #expect(comparison.shops.map(\.premium) == [nil, nil])
        #expect(PricesComparison([]).shops.isEmpty)
    }
}
