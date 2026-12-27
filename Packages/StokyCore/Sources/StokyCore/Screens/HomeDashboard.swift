import StokyAPI

// Inicio: `stoky/src/app/(dashboard)/dashboard/page.tsx`.

/// "Se está acabando": what to buy, out of stock first.
public struct HomeRestock {
    /// The question the filtered inventory asks too, so the two cannot disagree.
    public static let question = StockOverviewInput(needsRestock: true, limit: 100)
    /// `MAX_ROWS`: what each group shows before it defers to the inventory.
    static let mostRows = 5

    public let rows: [StockOverviewRow]
    /// How many more there are.
    public let hidden: Int

    public init(_ overview: StockOverview, pending: [QueuedOperation]) {
        // A purchase that has not been sent may already have settled one.
        let short = Projection.stock(overview.products, pending: pending)
            .filter { Stock.needsRestock(total: $0.totalStock, minStock: $0.minStock) }
            .sorted { $0.totalStock < $1.totalStock }
        rows = Array(short.prefix(Self.mostRows))
        hidden = short.count - rows.count
    }

    /// "Quedan 1 kg (mínimo 2)". Nil when there is none: the badge says so.
    public static func amount(_ row: StockOverviewRow, _ text: Quantity.Translate) -> String? {
        guard row.totalStock > 0 else { return nil }
        return text("dashboard.restockLow", ["quantity": row.totalStock, "minimum": row.minStock ?? 0,
                                             "unit": Quantity.unit(row.defaultUnit, count: row.totalStock, text)])
    }
}

/// "Caduca en los próximos 7 días": what is past its date, then what is near it.
public struct HomeExpiry {
    public static let question = ExpiringInput(days: 7)

    public struct Row: Identifiable {
        /// Its `quantity` is what is left once the queue is sent.
        public var batch: DatedBatch
        /// Whole calendar days, negative once past.
        public let days: Int
        public var id: String { batch.id }
    }

    public let rows: [Row]
    public let hasMore: Bool

    public init(expired: [DatedBatch], expiring: [DatedBatch], pending: [QueuedOperation]) {
        func left(_ batches: [DatedBatch], days: (DatedBatch) -> Int) -> [Row] {
            batches.compactMap { batch in
                var row = Row(batch: batch, days: days(batch))
                row.batch.quantity = Projection.left(of: batch, pending: pending)
                return row.batch.quantity > 0 ? row : nil
            }
        }
        let past = left(expired) { -($0.daysExpired ?? 0) }
        // Two answers, maybe from either side of midnight: a batch can be in both.
        let near = left(expiring) { $0.daysUntilExpiry ?? 0 }.filter { row in !past.contains { $0.id == row.id } }
        rows = Array(past.prefix(HomeRestock.mostRows) + near.prefix(HomeRestock.mostRows))
        hasMore = max(past.count, near.count) > HomeRestock.mostRows
    }
}
