import Foundation
import StokyAPI

/// How a product's price has moved (`stoky/src/components/price/PriceChart.tsx`),
/// as a chart and as a table of the same numbers.
public struct PricesChart {
    /// `SERIES_LIMIT`: there are four colours, and none is used twice.
    static let mostSeries = 4

    /// A row of the table: a day, and the price at each shop seen on it.
    public struct Day: Identifiable {
        public let date: Date
        public fileprivate(set) var prices: [String: Double]
        public var id: Date { date }
    }

    public struct Point: Identifiable {
        public let store: String
        public let date: Date
        public let price: Double
        public var id: String { "\(date.timeIntervalSince1970) \(store)" }
    }

    /// Every shop, by when it was first seen. The table has them all.
    public let stores: [String]
    public let days: [Day]
    /// The shops the chart has a colour for, and their points.
    public let series: [String]
    public let points: [Point]
    public let currency: String

    /// - Parameter history: oldest first, as `price.getHistory` sends it.
    public init(_ history: [PriceRecord], calendar: Calendar = .current) {
        var (stores, days) = ([String](), [Day]())
        for record in history {
            guard let price = record.unitPrice else { continue }
            let (store, date) = (record.store.name, calendar.startOfDay(for: record.recordedAt))
            if !stores.contains(store) { stores.append(store) }
            if days.last?.date != date { days.append(Day(date: date, prices: [:])) }
            days[days.count - 1].prices[store] = price
        }
        let series = Array(stores.prefix(Self.mostSeries))
        self.stores = stores
        self.days = days
        self.series = series
        points = days.flatMap { day in
            series.compactMap { store in day.prices[store].map { Point(store: store, date: day.date, price: $0) } }
        }
        currency = history.first?.currency ?? Money.defaultCurrency
    }
}

/// Where a product is cheapest (`stoky/src/components/price/StoreComparison.tsx`).
public struct PricesComparison {
    public struct Shop: Identifiable {
        public let record: PriceRecord
        public let unitPrice: Double
        public let isBest: Bool
        /// Whole percent over the cheapest. Nil for that one, and when it was free.
        let premium: Int?
        public var id: String { record.id }
    }

    /// Cheapest first.
    public let shops: [Shop]
    /// What the bars are measured against, from zero.
    public let dearest: Double

    /// - Parameter latest: `price.getLatestPrices`, one for each shop.
    public init(_ latest: [PriceRecord]) {
        let ranked = Prices.ranked(latest)
        let best = ranked.first?.unitPrice ?? 0
        shops = ranked.enumerated().map { index, record in
            let price = record.unitPrice ?? 0
            return Shop(record: record, unitPrice: price, isBest: index == 0,
                        premium: index == 0 || best <= 0 ? nil : Int(((price / best - 1) * 100).rounded()))
        }
        dearest = shops.last?.unitPrice ?? 0
    }

    /// "Media 1,12 € en 3 tiendas"
    public func summary(_ text: Quantity.Translate) -> String {
        let average = shops.map(\.unitPrice).reduce(0, +) / Double(max(1, shops.count))
        let currency = shops.first?.record.currency ?? Money.defaultCurrency
        return text("prices.comparisonSummary", ["average": Money.unitPrice(average, currency), "count": shops.count])
    }

    /// Under the bar: how much dearer, what was paid when it was not for one, and when.
    public static func detail(_ shop: Shop, _ text: Quantity.Translate) -> String {
        let record = shop.record
        var parts: [String] = []
        if let premium = shop.premium { parts.append(text("prices.premiumOver", ["percent": "\(premium)%"])) }
        if record.quantity != 1 {
            parts.append(text("prices.paidFor", [
                "total": Money.text(record.price, record.currency), "quantity": record.quantity,
                "unit": Quantity.unit(record.unit, count: record.quantity, text),
            ]))
        }
        parts.append(text("prices.recordedOn", ["date": Dates.day(record.recordedAt, .short)]))
        return parts.joined(separator: " · ")
    }
}
