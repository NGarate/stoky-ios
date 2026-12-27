import StokyAPI

/// Precios: `stoky/src/app/(dashboard)/prices/page.tsx`. Always by the unit: a
/// record's `price` is what was paid for all of its `quantity`.
public enum Prices {
    /// "0,89 € por unidad"
    public static func perUnit(_ record: PriceRecord, _ text: Quantity.Translate) -> String? {
        record.unitPrice.map { price in
            let unit = Quantity.unit(record.unit, count: 1, text)
            return "\(Money.unitPrice(price, record.currency)) \(text("prices.perUnit", ["unit": unit]))"
        }
    }

    /// "Último precio" of a row of `price.getProductPrices`.
    public static func last(of product: Product, _ text: Quantity.Translate) -> String {
        product.priceRecords?.first.flatMap { perUnit($0, text) } ?? text("prices.noPrices", [:])
    }

    /// Cheapest first (`BestPriceIndicator.tsx`, `StoreComparison.tsx`).
    public static func ranked(_ records: [PriceRecord]) -> [PriceRecord] {
        records.filter { $0.unitPrice != nil }.sorted { $0.unitPrice! < $1.unitPrice! }
    }
}
