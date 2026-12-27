import Foundation

// `stoky/src/server/trpc/routers/product.ts` and `validations/product.ts`.

/// The Prisma row, plus what each resolver puts beside it.
public struct Product: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var barcode: String?
    public var brand: String?
    public var category: String?
    public var imageUrl: String?
    public var defaultUnit: String
    public var minStock: Double?
    /// Raw Open Food Facts payload; `StokyCore.Rating` reads it. Absent from the
    /// lists, a product inside a row of one included: ask `getById`.
    public var openFoodFactsData: JSONValue?
    public var createdAt: Date
    public var updatedAt: Date

    /// Sent by `list`, `getById`, `getByBarcode` and `scanBarcode`. Absent, not
    /// zero, everywhere else, a product inside another row included.
    public var totalStock: Double?
    /// Newest first. Only `getById` sends them.
    public var stockEntries: [StockEntry]?
    /// Newest first. Only `getById` and `price.getProductPrices` send them.
    public var priceRecords: [PriceRecord]?

    /// For the row of an addition the server has not heard of yet, whose
    /// product may be known only by name.
    public init(id: String, name: String, barcode: String? = nil, brand: String? = nil, category: String? = nil,
                imageUrl: String? = nil, defaultUnit: String, minStock: Double? = nil,
                openFoodFactsData: JSONValue? = nil, createdAt: Date, updatedAt: Date, totalStock: Double? = nil,
                stockEntries: [StockEntry]? = nil, priceRecords: [PriceRecord]? = nil) {
        self.id = id
        self.name = name
        self.barcode = barcode
        self.brand = brand
        self.category = category
        self.imageUrl = imageUrl
        self.defaultUnit = defaultUnit
        self.minStock = minStock
        self.openFoodFactsData = openFoodFactsData
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.totalStock = totalStock
        self.stockEntries = stockEntries
        self.priceRecords = priceRecords
    }
}

/// `productPaginationSchema`. The cursor is the previous page's `nextCursor`.
public struct ProductListInput: TRPCInput {
    public var cursor: String?
    public var limit: Int
    public var search: String?

    public init(cursor: String? = nil, limit: Int = 20, search: String? = nil) {
        self.cursor = cursor
        self.limit = limit
        self.search = search
    }
}

public struct ProductPage: Codable, Hashable, Sendable {
    public var products: [Product]
    public var nextCursor: String?
}

/// `productByBarcodeSchema`: 6 to 14 digits, nothing else.
public struct BarcodeInput: TRPCInput {
    public var barcode: String
    public init(barcode: String) { self.barcode = barcode }

    public static func isValid(_ barcode: String) -> Bool {
        let digits = barcode.trimmingCharacters(in: .whitespacesAndNewlines)
        return (6...14).contains(digits.count) && digits.allSatisfy { ("0"..."9").contains($0) }
    }
}

public struct ScanResult: Codable, Hashable, Sendable {
    public enum Source: String, Codable, Sendable {
        case local
        case openFoodFacts = "open_food_facts"
        case notFound = "not_found"
    }

    public var product: Product?
    public var source: Source
}

/// Most used first.
public struct ProductSuggestions: Codable, Hashable, Sendable {
    public var brands: [String]
    public var categories: [String]
    public var units: [String]
}

/// `productSchema`. A product in dozens is stored in units.
public struct CreateProductInput: TRPCInput {
    public var name: String
    public var barcode: String?
    public var brand: String?
    public var category: String?
    public var defaultUnit: String
    public var minStock: Double?

    public init(name: String, barcode: String? = nil, brand: String? = nil, category: String? = nil,
                defaultUnit: String = "unit", minStock: Double? = nil) {
        self.name = name
        self.barcode = barcode
        self.brand = brand
        self.category = category
        self.defaultUnit = defaultUnit
        self.minStock = minStock
    }
}

/// `updateProductSchema`. `.some(nil)` clears a field; an empty string is a 400.
public struct UpdateProductInput: TRPCInput {
    public var id: String
    public var name: String?
    public var barcode: String??
    public var brand: String??
    public var category: String??
    public var defaultUnit: String?
    public var minStock: Double??

    public init(id: String, name: String? = nil, barcode: String?? = nil, brand: String?? = nil,
                category: String?? = nil, defaultUnit: String? = nil, minStock: Double?? = nil) {
        self.id = id
        self.name = name
        self.barcode = barcode
        self.brand = brand
        self.category = category
        self.defaultUnit = defaultUnit
        self.minStock = minStock
    }
}
