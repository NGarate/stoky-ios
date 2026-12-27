import Foundation
import StokyAPI

/// A product's movements with what each one left
/// (`src/lib/inventory/stockLedger.ts`).
public struct StockLedger {
    public struct Line: Identifiable {
        public let entry: StockEntry
        /// The stock right after it.
        public let total: Double
        public var id: String { entry.id }

        /// "+2 unidades", "-1.5 kg"
        public func change(_ text: Quantity.Translate) -> String {
            (entry.quantity > 0 ? "+" : "") + Quantity.text(entry.quantity, entry.unit, text)
        }
    }

    /// Newest first.
    public let lines: [Line]

    /// Backwards from the one number known to be true, what there is now: with
    /// only part of the history loaded, every total is still exact.
    public init(newestFirst entries: [StockEntry], totalNow: Double) {
        var total = totalNow
        lines = entries.map { entry in
            defer { total = Amount.kept(total - entry.quantity) }
            return Line(entry: entry, total: total)
        }
    }

    /// The chart in a sentence (`products.chartSummary`). Nil with nothing to draw.
    public func summary(unit: String, _ text: Quantity.Translate, day: (Date) -> String) -> [String: String]? {
        let totals = lines.map(\.total)
        guard let first = lines.last, let last = lines.first, let low = totals.min(), let high = totals.max() else { return nil }
        return ["from": day(first.entry.createdAt), "to": day(last.entry.createdAt),
                "low": Quantity.number(low), "high": Quantity.text(high, unit, text)]
    }
}
