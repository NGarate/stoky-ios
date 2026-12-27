import Foundation

// `stoky/src/server/trpc/routers/inventory.ts` and `validations/inventory.ts`.
//
// An expiry date is a calendar day, held as that day's UTC midnight, both ways
// (`stoky/src/lib/dates.ts`).

/// `stockOverviewSchema`. Offset paging.
public struct StockOverviewInput: TRPCInput {
    public enum Sort: String, Encodable, Sendable { case name, stock }
    public enum Direction: String, Encodable, Sendable { case asc, desc }

    public var locationId: String?
    public var category: String?
    public var search: String?
    public var lowStock: Bool?
    public var needsRestock: Bool?
    public var sort: Sort
    public var direction: Direction
    public var page: Int
    public var limit: Int

    public init(locationId: String? = nil, category: String? = nil, search: String? = nil,
                lowStock: Bool? = nil, needsRestock: Bool? = nil, sort: Sort = .name,
                direction: Direction = .asc, page: Int = 1, limit: Int = 20) {
        self.locationId = locationId
        self.category = category
        self.search = search
        self.lowStock = lowStock
        self.needsRestock = needsRestock
        self.sort = sort
        self.direction = direction
        self.page = page
        self.limit = limit
    }
}

public struct StockOverviewRow: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var category: String?
    public var defaultUnit: String
    public var minStock: Double?
    public var totalStock: Double
    /// What the shopping lists already ask for, in the product's own unit.
    public var onListQuantity: Double
    public var isLowStock: Bool
}

public struct StockOverview: Codable, Hashable, Sendable {
    public var products: [StockOverviewRow]
    public var total: Int
    public var page: Int
    public var pageCount: Int
}

public enum StockOperation: String, Codable, Sendable {
    case purchase = "PURCHASE"
    case consume = "CONSUME"
    case adjust = "ADJUST"
}

/// One movement of the ledger. `quantity` is signed.
public struct StockEntry: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var productId: String
    public var quantity: Double
    /// What is left of a batch; `nil` on a withdrawal, which names its `batchId`.
    public var remaining: Double?
    public var unit: String
    public var expirationDate: Date?
    public var locationId: String?
    public var operationType: StockOperation
    public var note: String?
    public var batchId: String?
    public var createdBy: String
    public var createdAt: Date
    /// `nil` when it has none; absent from `receipt.getAppliedSummary`.
    public var location: StorageLocation?
    /// Absent from `getStockHistory` and `product.getById`.
    public var product: Product?
}

/// `addStockSchema` plus the resolver's own `price` and `storeId`. The price is
/// the total paid, and is kept only beside a store.
public struct AddStockInput: TRPCInput {
    public var productId: String
    public var quantity: Double
    public var unit: String
    public var expirationDate: Date?
    public var locationId: String?
    public var note: String?
    public var price: Double?
    public var storeId: String?

    public static var dateKeys: Set<String> { ["expirationDate"] }

    public init(productId: String, quantity: Double, unit: String, expirationDate: Date? = nil,
                locationId: String? = nil, note: String? = nil, price: Double? = nil, storeId: String? = nil) {
        self.productId = productId
        self.quantity = quantity
        self.unit = unit
        self.expirationDate = expirationDate
        self.locationId = locationId
        self.note = note
        self.price = price
        self.storeId = storeId
    }
}

/// `consumeStockSchema` plus `consumeFromLocationId`.
public struct ConsumeStockInput: TRPCInput {
    public var productId: String
    public var quantity: Double
    public var unit: String
    public var batchId: String?
    public var expirationDate: Date?
    public var locationId: String?
    public var consumeFromLocationId: String?
    public var note: String?

    public static var dateKeys: Set<String> { ["expirationDate"] }

    public init(productId: String, quantity: Double, unit: String, batchId: String? = nil,
                expirationDate: Date? = nil, locationId: String? = nil,
                consumeFromLocationId: String? = nil, note: String? = nil) {
        self.productId = productId
        self.quantity = quantity
        self.unit = unit
        self.batchId = batchId
        self.expirationDate = expirationDate
        self.locationId = locationId
        self.consumeFromLocationId = consumeFromLocationId
        self.note = note
    }
}

/// `adjustStockSchema`. Signed quantity, never zero; `expectedStock` makes the
/// server refuse with 409 if someone else moved the stock first.
public struct AdjustStockInput: TRPCInput {
    public var productId: String
    public var quantity: Double
    public var unit: String
    public var reason: String
    public var expectedStock: Double?
    public var expirationDate: Date?
    public var locationId: String?
    public var note: String?

    public static var dateKeys: Set<String> { ["expirationDate"] }

    public init(productId: String, quantity: Double, unit: String, reason: String,
                expectedStock: Double? = nil, expirationDate: Date? = nil,
                locationId: String? = nil, note: String? = nil) {
        self.productId = productId
        self.quantity = quantity
        self.unit = unit
        self.reason = reason
        self.expectedStock = expectedStock
        self.expirationDate = expirationDate
        self.locationId = locationId
        self.note = note
    }
}

public struct StockHistoryInput: TRPCInput {
    public var productId: String
    public var cursor: String?
    public var limit: Int

    public init(productId: String, cursor: String? = nil, limit: Int = 20) {
        self.productId = productId
        self.cursor = cursor
        self.limit = limit
    }
}

public struct StockHistoryPage: Codable, Hashable, Sendable {
    /// Newest first.
    public var entries: [StockEntry]
    public var nextCursor: String?
}

public struct ExpiringInput: TRPCInput {
    public var days: Int
    public var locationId: String?

    public init(days: Int = 7, locationId: String? = nil) {
        self.days = days
        self.locationId = locationId
    }
}

public struct ExpiredInput: TRPCInput {
    public var locationId: String?
    public init(locationId: String? = nil) { self.locationId = locationId }
}

/// A batch with an expiry date and something left of it. Days are whole
/// calendar days in the server's time zone, so they are not recomputed here.
public struct DatedBatch: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var productId: String
    /// What is left, unlike a `StockEntry`'s.
    public var quantity: Double
    public var unit: String
    public var expirationDate: Date
    public var locationId: String?
    public var location: StorageLocation?
    public var product: Product
    /// `getExpiringItems` only; zero is today.
    public var daysUntilExpiry: Int?
    /// `getExpiringItems` only.
    public var isExpiringSoon: Bool?
    /// `getExpiredItems` only; one or more.
    public var daysExpired: Int?
}
