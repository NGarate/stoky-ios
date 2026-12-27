import Foundation
import StokyAPI

/// `stoky/src/lib/prices/unitPrice.ts`: what one unit cost. A record's `price`
/// is the total paid for its `quantity`, so nothing compares until it is
/// divided. Every `price.*` read comes from the server already divided
/// (`PriceRecord.unitPrice`); this is for records that do not.
public enum UnitPrice {
    /// Nil for a quantity that is not positive: such a record compares with nothing.
    public static func of(price: Double, quantity: Double) -> Double? {
        quantity > 0 ? exactly(price, quantity, /) : nil
    }

    /// The records restated in one unit. One that cannot be is left out, or
    /// euros a gram would stand beside euros a kilo. `price` is still what was paid.
    public static func records(_ records: [PriceRecord], in unit: String) -> [PriceRecord] {
        records.compactMap { record in
            guard let factor = Units.conversion(from: record.unit, to: unit) else { return nil }
            var record = record
            record.quantity = exactly(record.quantity, factor, *)
            record.unit = unit
            return record
        }
    }

    /// Fills in each `unitPrice`, and leaves out the records that have none.
    public static func priced(_ records: [PriceRecord]) -> [PriceRecord] {
        records.compactMap { record in
            var record = record
            record.unitPrice = of(price: record.price, quantity: record.quantity)
            return record.unitPrice == nil ? nil : record
        }
    }

    /// In decimals, as the web: 9.6 / 12 in doubles is 0.7999999999999999. By
    /// way of text, because `Decimal` and `Double` do not convert exactly.
    private static func exactly(_ a: Double, _ b: Double, _ operation: (Decimal, Decimal) -> Decimal) -> Double {
        guard let x = Decimal(string: "\(a)"), let y = Decimal(string: "\(b)") else { return .nan }
        return Double(operation(x, y).description) ?? .nan
    }
}
