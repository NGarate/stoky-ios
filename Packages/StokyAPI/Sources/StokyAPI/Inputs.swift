import Foundation

// Inputs, one per Zod schema in `stoky/src/lib/validations/`. The comment on
// each names the schema it mirrors; `dateKeys` lists its `z.date()` fields.
// Optional fields are `nil` to omit the key — Zod `.optional()` accepts a
// missing key and not every schema accepts an explicit `null`.

public struct ByID: TRPCInput {
    public var id: String
    public init(id: String) { self.id = id }
}

// MARK: auth

/// `registerSchema` — `validations/auth.ts`
public struct RegisterInput: TRPCInput {
    public var email: String
    public var name: String
    public var password: String
    public var householdName: String?

    public init(email: String, name: String, password: String, householdName: String? = nil) {
        self.email = email
        self.name = name
        self.password = password
        self.householdName = householdName
    }
}

// MARK: product

/// `productPaginationSchema` — `validations/product.ts`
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

/// `productByBarcodeSchema`: 6 to 14 digits, nothing else.
public struct BarcodeInput: TRPCInput {
    public var barcode: String
    public init(barcode: String) { self.barcode = barcode }

    public static func isValid(_ barcode: String) -> Bool {
        let digits = barcode.trimmingCharacters(in: .whitespaces)
        return (6...14).contains(digits.count) && digits.allSatisfy(\.isNumber)
    }
}

/// `productSearchSchema`
public struct ProductSearchInput: TRPCInput {
    public var query: String
    public var limit: Int
    public init(query: String, limit: Int = 10) {
        self.query = query
        self.limit = limit
    }
}

/// `productSchema`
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

// MARK: inventory

/// `stockOverviewSchema` — `validations/inventory.ts`. Offset paging.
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

/// `addStockSchema` plus the resolver's own `price` and `storeId`.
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

public struct ExpiringInput: TRPCInput {
    public var days: Int
    public var locationId: String?
    public init(days: Int = 7, locationId: String? = nil) {
        self.days = days
        self.locationId = locationId
    }
}

// MARK: shopping

/// `shoppingListQuerySchema` — `validations/shopping.ts`
public struct ShoppingListQuery: TRPCInput {
    public var includeCompleted: Bool
    public init(includeCompleted: Bool = false) { self.includeCompleted = includeCompleted }
}

/// `shoppingListSchema`
public struct CreateShoppingListInput: TRPCInput {
    public var name: String
    public var isAutoGenerated: Bool
    public init(name: String, isAutoGenerated: Bool = false) {
        self.name = name
        self.isAutoGenerated = isAutoGenerated
    }
}

/// `shoppingItemFields`; the replayable half is added by `Replayed`.
public struct AddShoppingItemInput: TRPCInput {
    public var shoppingListId: String
    public var productId: String
    public var quantity: Double
    public var unit: String?
    public var storeId: String?

    public init(shoppingListId: String, productId: String, quantity: Double = 1,
                unit: String? = nil, storeId: String? = nil) {
        self.shoppingListId = shoppingListId
        self.productId = productId
        self.quantity = quantity
        self.unit = unit
        self.storeId = storeId
    }
}

/// `updateShoppingItemSchema`. Sending `quantity` without `quantityUnit` is a
/// 400: the server wants the unit confirmed with the amount.
public struct UpdateShoppingItemInput: TRPCInput {
    public var id: String
    public var isChecked: Bool?
    public var quantity: Double?
    public var quantityUnit: String?
    public var storeId: String?

    public init(id: String, isChecked: Bool? = nil, quantity: Double? = nil,
                quantityUnit: String? = nil, storeId: String? = nil) {
        self.id = id
        self.isChecked = isChecked
        self.quantity = quantity
        self.quantityUnit = quantityUnit
        self.storeId = storeId
    }
}

// MARK: receipt

/// `receipt.upload`. The image goes as base64 inside JSON, so a 10 MiB JPEG
/// becomes a 13.4 MiB body against the proxy's 15 MiB cap; the app resizes
/// first (`docs/PLAN.md`, receipts). HEIC is refused by the server: convert.
public struct UploadReceiptInput: TRPCInput {
    public enum MIMEType: String, Encodable, Sendable {
        case jpeg = "image/jpeg"
        case png = "image/png"
        case webp = "image/webp"
    }

    public var fileBase64: String
    public var mimeType: MIMEType
    public var storeId: String?
    public var purchaseDate: Date?

    public static var dateKeys: Set<String> { ["purchaseDate"] }

    /// Decoded bytes the server accepts at most.
    public static let maxBytes = 10 * 1024 * 1024

    public init(imageData: Data, mimeType: MIMEType, storeId: String? = nil, purchaseDate: Date? = nil) {
        self.fileBase64 = imageData.base64EncodedString()
        self.mimeType = mimeType
        self.storeId = storeId
        self.purchaseDate = purchaseDate
    }
}

public struct ReceiptIDInput: TRPCInput {
    public var receiptId: String
    public init(receiptId: String) { self.receiptId = receiptId }
}

public struct ReceiptListInput: TRPCInput {
    public var status: ReceiptStatus?
    public var limit: Int
    public var cursor: String?
    public init(status: ReceiptStatus? = nil, limit: Int = 20, cursor: String? = nil) {
        self.status = status
        self.limit = limit
        self.cursor = cursor
    }
}

/// `receiptItemMatchSchema`: a discriminated union on `action`.
public enum ReceiptItemAction: Encodable, Sendable, Hashable {
    case match(productId: String)
    case create(customName: String)
    case skip

    enum CodingKeys: String, CodingKey { case action, productId, customName }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .match(let productId):
            try container.encode("MATCH", forKey: .action)
            try container.encode(productId, forKey: .productId)
        case .create(let customName):
            try container.encode("CREATE", forKey: .action)
            try container.encode(customName, forKey: .customName)
        case .skip:
            try container.encode("SKIP", forKey: .action)
        }
    }
}

public struct ConfirmReceiptItemInput: TRPCInput {
    public var receiptId: String
    public var itemId: String
    public var action: ReceiptItemAction

    public init(receiptId: String, itemId: String, action: ReceiptItemAction) {
        self.receiptId = receiptId
        self.itemId = itemId
        self.action = action
    }

    enum CodingKeys: String, CodingKey { case receiptId, itemId }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(receiptId, forKey: .receiptId)
        try container.encode(itemId, forKey: .itemId)
        try action.encode(to: encoder)
    }
}

// MARK: price

/// `priceHistorySchema` — `validations/price.ts`
public struct PriceHistoryInput: TRPCInput {
    public var productId: String
    public var storeId: String?
    public var days: Int
    public init(productId: String, storeId: String? = nil, days: Int = 90) {
        self.productId = productId
        self.storeId = storeId
        self.days = days
    }
}

public struct ProductIDInput: TRPCInput {
    public var productId: String
    public init(productId: String) { self.productId = productId }
}

// MARK: store

/// `storeQuerySchema` — `validations/store.ts`
public struct StoreQuery: TRPCInput {
    public var search: String?
    public var limit: Int
    public init(search: String? = nil, limit: Int = 50) {
        self.search = search
        self.limit = limit
    }
}
