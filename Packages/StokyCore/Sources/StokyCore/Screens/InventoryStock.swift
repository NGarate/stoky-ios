import Foundation
import StokyAPI

/// How Inventario can be ordered: `SORT_PARAMS` in
/// `src/app/(dashboard)/inventory/page.tsx`.
public enum InventoryOrder: CaseIterable, Sendable {
    case nameAZ, nameZA, stockLow, stockHigh

    public var labelKey: String {
        switch self {
        case .nameAZ: "inventory.sortNameAz"
        case .nameZA: "inventory.sortNameZa"
        case .stockLow: "inventory.sortStockLow"
        case .stockHigh: "inventory.sortStockHigh"
        }
    }
}

/// What Inventario is showing. Asking for something else goes back to its
/// first page: page 4 of a search that has just changed is page 4 of nothing.
public struct InventoryQuestion: Equatable, Sendable {
    public let restockOnly: Bool
    public private(set) var search = ""
    public var order = InventoryOrder.nameAZ { didSet { page = 1 } }
    public var page = 1

    public init(restockOnly: Bool) { self.restockOnly = restockOnly }

    public mutating func search(for text: String) {
        search = text.trimmingCharacters(in: .whitespacesAndNewlines)
        page = 1
    }

    public var input: StockOverviewInput {
        StockOverviewInput(search: search.isEmpty ? nil : search, needsRestock: restockOnly ? true : nil,
                           sort: order == .nameAZ || order == .nameZA ? .name : .stock,
                           direction: order == .nameAZ || order == .stockLow ? .asc : .desc,
                           page: page, limit: 20)
    }
}

/// One page of Inventario, with what has not been sent yet folded on.
public struct InventoryPage {
    /// Why there is no row.
    public enum Empty: Equatable, Sendable {
        case noProducts
        case noMatch(String)
        case nothingToRestock
        /// Of this many pages: rows went while a late one was open.
        case pastEnd(Int)
    }

    public let rows: [StockOverviewRow]
    /// Nil when there are rows.
    public let empty: Empty?

    public init(_ answer: StockOverview, to question: InventoryQuestion, pending: [QueuedOperation]) {
        rows = Projection.stock(answer.products, pending: pending)
        empty = if !answer.products.isEmpty {
            nil
        } else if answer.pageCount > 0, answer.page > answer.pageCount {
            // First: with a search, "nothing matches" would be false.
            .pastEnd(answer.pageCount)
        } else if !question.search.isEmpty {
            .noMatch(question.search)
        } else {
            question.restockOnly ? .nothingToRestock : .noProducts
        }
    }
}

extension StockOverviewRow {
    /// One answer for the row's tint, its amount and its badge.
    public var state: Stock.State { Stock.state(total: totalStock, isLow: isLowStock) }
}

/// What has gone off or is about to, above the list
/// (`src/components/inventory/ExpiringItems.tsx`).
public struct InventoryExpiry {
    public static let days = 7
    static let shownPerGroup = 5

    public struct Group {
        public let count: Int
        public let shown: [DatedBatch]
        public var more: Int { count - shown.count }

        init(_ batches: [DatedBatch], pending: [QueuedOperation]) {
            let left = batches.compactMap { batch in
                var batch = batch
                batch.quantity = Projection.left(of: batch, pending: pending)
                return batch.quantity > 0 ? batch : nil
            }
            count = left.count
            shown = Array(left.prefix(shownPerGroup))
        }
    }

    public let expired: Group
    public let expiring: Group

    public init(expired: [DatedBatch], expiring: [DatedBatch], pending: [QueuedOperation]) {
        self.expired = Group(expired, pending: pending)
        self.expiring = Group(expiring, pending: pending)
    }

    /// As `ExpiryStatusBadge` takes them: each of the two reads counts its own way.
    public static func days(of batch: DatedBatch) -> Int {
        batch.daysExpired.map { -$0 } ?? batch.daysUntilExpiry ?? 0
    }
}
