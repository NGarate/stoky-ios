import Foundation

// Rows as the server returns them. Each mirrors a Prisma model in
// `stoky/prisma/schema.prisma` or a resolver's return shape, named by the
// procedure. Fields the app does not read are left out: `JSONDecoder` ignores
// unknown keys, so a server that grows a column keeps decoding here.

public enum HouseholdRole: String, Codable, Sendable, CaseIterable {
    case owner = "OWNER"
    case admin = "ADMIN"
    case member = "MEMBER"
    case kitchen = "KITCHEN"

    /// `CAPABILITY_ROLES` in `stoky/src/server/trpc/trpc.ts`.
    public var canWrite: Bool { self != .kitchen }
    public var isAdmin: Bool { self == .owner || self == .admin }
}

public enum ReceiptStatus: String, Codable, Sendable, CaseIterable {
    case uploading = "UPLOADING"
    case processing = "PROCESSING"
    case parsed = "PARSED"
    case needsReview = "NEEDS_REVIEW"
    case confirmed = "CONFIRMED"
    case applied = "APPLIED"
    case failed = "FAILED"

    /// The matcher has finished; the app can stop polling `receipt.getStatus`.
    public var isSettled: Bool {
        switch self {
        case .uploading, .processing, .parsed: return false
        case .needsReview, .confirmed, .applied, .failed: return true
        }
    }
}

public enum MatchStatus: String, Codable, Sendable {
    case pending = "PENDING"
    case autoMatched = "AUTO_MATCHED"
    case userConfirmed = "USER_CONFIRMED"
    case userCreated = "USER_CREATED"
    case skipped = "SKIPPED"
}

public enum StockOperation: String, Codable, Sendable {
    case purchase = "PURCHASE"
    case consume = "CONSUME"
    case adjust = "ADJUST"
    case transfer = "TRANSFER"
}

public struct Household: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
}

/// `auth.me`
public struct Me: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var email: String
    public var name: String?
    public var locale: String
    public var snackbarDuration: String
    public var role: HouseholdRole
    public var household: Household?
}

/// `household.current`
public struct CurrentHousehold: Codable, Hashable, Sendable {
    public var household: Household?
    public var role: HouseholdRole
}

public struct Product: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var barcode: String?
    public var brand: String?
    public var category: String?
    public var imageUrl: String?
    public var defaultUnit: String
    public var minStock: Double?
    /// Raw Open Food Facts payload; `StokyCore.Rating` reads it.
    public var openFoodFactsData: JSONValue?
    public var householdId: String
    public var createdAt: Date
    public var updatedAt: Date
}

/// One element of `product.list`'s `products`.
public struct ProductWithStock: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var barcode: String?
    public var brand: String?
    public var category: String?
    public var imageUrl: String?
    public var defaultUnit: String
    public var minStock: Double?
    public var openFoodFactsData: JSONValue?
    public var totalStock: Double
    public var createdAt: Date
    public var updatedAt: Date
}

public struct ProductPage: Codable, Hashable, Sendable {
    public var products: [ProductWithStock]
    public var nextCursor: String?
}

/// One row of `inventory.getStockOverview`.
public struct StockOverviewRow: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var category: String?
    public var defaultUnit: String
    public var minStock: Double?
    public var totalStock: Double
    public var onListQuantity: Double
    public var isLowStock: Bool
}

public struct StockOverview: Codable, Hashable, Sendable {
    public var products: [StockOverviewRow]
    public var total: Int
    public var page: Int
    public var pageCount: Int
}

public struct StorageLocation: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var parentId: String?
}

public struct StockEntry: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var productId: String
    public var quantity: Double
    public var unit: String
    public var expirationDate: Date?
    public var locationId: String?
    public var operationType: StockOperation
    public var note: String?
    public var batchId: String?
    public var createdBy: String
    public var createdAt: Date
    public var location: StorageLocation?
}

public struct StockHistoryPage: Codable, Hashable, Sendable {
    public var entries: [StockEntry]
    public var nextCursor: String?
}

public struct Store: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var address: String?
}

public struct PriceRecord: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var productId: String
    public var storeId: String
    public var price: Double
    public var currency: String
    public var unit: String
    public var quantity: Double
    public var recordedAt: Date
    public var receiptId: String?
}

public struct ShoppingItem: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var shoppingListId: String
    public var productId: String
    public var quantity: Double
    public var unit: String?
    public var isChecked: Bool
    public var checkedAt: Date?
    public var storeId: String?
    public var product: Product?
}

public struct ShoppingList: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var isAutoGenerated: Bool
    public var createdAt: Date
    public var updatedAt: Date
    public var items: [ShoppingItem]?
}

/// One row of `shopping.getBuyList`, the flattened list Screen A reads.
public struct BuyListRow: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var quantity: Double
    public var unit: String
    public var isChecked: Bool
    public var productId: String
    public var listId: String
    public var listName: String
    public var stock: Double
    public var minStock: Double?
}

public struct Receipt: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var status: ReceiptStatus
    public var storeId: String?
    public var purchaseDate: Date?
    public var totalAmount: Double?
    public var createdAt: Date
    public var processedAt: Date?
}

/// `receipt.getStatus`: the receipt plus how far the matcher has got.
public struct ReceiptProgress: Codable, Hashable, Sendable {
    public var total: Int
    public var processed: Int
}

public struct ReceiptStatusReport: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var status: ReceiptStatus
    public var storeId: String?
    public var purchaseDate: Date?
    public var totalAmount: Double?
    public var createdAt: Date
    public var processedAt: Date?
    public var progress: ReceiptProgress
}

public struct MatchCandidate: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var similarity: Double?
}

public struct ReceiptItem: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var receiptId: String
    public var rawText: String
    public var parsedName: String?
    public var parsedPrice: Double?
    public var parsedQuantity: Double?
    public var matchedProductId: String?
    public var matchConfidence: Double?
    public var matchStatus: MatchStatus
    public var matchedProduct: Product?
    public var candidates: [MatchCandidate]?
}

/// `receipt.getReceiptWithItems`
public struct ReceiptWithItems: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var status: ReceiptStatus
    public var storeId: String?
    public var store: Store?
    public var purchaseDate: Date?
    public var totalAmount: Double?
    public var rawOcrText: String?
    public var createdAt: Date
    public var processedAt: Date?
    public var items: [ReceiptItem]
}

public struct ReceiptPage: Codable, Hashable, Sendable {
    public var items: [Receipt]
    public var nextCursor: String?
}

/// `product.scanBarcode`
public struct ScanResult: Codable, Hashable, Sendable {
    public enum Source: String, Codable, Sendable {
        case local
        case openFoodFacts = "open_food_facts"
        case notFound = "not_found"
    }

    public var product: Product?
    public var source: Source
}
