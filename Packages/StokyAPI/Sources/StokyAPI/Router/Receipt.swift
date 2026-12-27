import Foundation

// `stoky/src/server/trpc/routers/receipt.ts` and `validations/receipt.ts`.

public enum ReceiptStatus: String, Codable, Sendable {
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

/// Four `[x, y]` corners in proportions of the photograph, top-left first and
/// clockwise: `receiptQuadSchema`.
public typealias ReceiptQuad = [[Double]]

/// `RECEIPT_HEADER` in the router.
public struct Receipt: Codable, Hashable, Sendable, Identifiable {
    public struct Count: Codable, Hashable, Sendable {
        public var items: Int
    }

    public var id: String
    public var status: ReceiptStatus
    public var storeId: String?
    /// Without its address. Absent from `upload`.
    public var store: Store?
    public var purchaseDate: Date?
    public var totalAmount: Double?
    public var createdAt: Date
    /// Absent from `upload`.
    public var count: Count?

    enum CodingKeys: String, CodingKey {
        case id, status, storeId, store, purchaseDate, totalAmount, createdAt
        case count = "_count"
    }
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

public struct ReceiptPage: Codable, Hashable, Sendable {
    public var items: [Receipt]
    public var nextCursor: String?
}

/// `receipt.upload`. The image goes as base64 inside JSON and may not pass
/// 10 MiB before it; the app resizes first (`docs/PLAN.md`, receipts). A shop is
/// named by id or by name, not both; a name finds the shop or creates it.
public struct UploadReceiptInput: TRPCInput {
    /// `RECEIPT_IMAGE_TYPES`
    public enum MIMEType: String, Encodable, Sendable {
        case jpeg = "image/jpeg"
        case png = "image/png"
        case webp = "image/webp"
        case heic = "image/heic"
        case heif = "image/heif"
    }

    public var fileBase64: String
    public var mimeType: MIMEType
    public var storeId: String?
    public var storeName: String?
    /// The ticket's corners; the whole photograph when left out.
    public var quad: ReceiptQuad?

    public init(imageData: Data, mimeType: MIMEType, storeId: String? = nil,
                storeName: String? = nil, quad: ReceiptQuad? = nil) {
        self.fileBase64 = imageData.base64EncodedString()
        self.mimeType = mimeType
        self.storeId = storeId
        self.storeName = storeName
        self.quad = quad
    }
}

public struct ReceiptIDInput: TRPCInput {
    public var receiptId: String
    public init(receiptId: String) { self.receiptId = receiptId }
}

/// `receiptRegionSchema`
public struct ReceiptRegionInput: TRPCInput {
    public var receiptId: String
    public var quad: ReceiptQuad

    public init(receiptId: String, quad: ReceiptQuad) {
        self.receiptId = receiptId
        self.quad = quad
    }
}

/// `receipt.getStatus`: how far the matcher has got, to poll.
public struct ReceiptStatusReport: Codable, Hashable, Sendable, Identifiable {
    public struct Progress: Codable, Hashable, Sendable {
        public var total: Int
        public var processed: Int
    }

    public var id: String
    public var status: ReceiptStatus
    public var progress: Progress
}

/// `receipt.getReceiptWithItems`
public struct ReceiptWithItems: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var status: ReceiptStatus
    public var storeId: String?
    /// Without its address.
    public var store: Store?
    public var purchaseDate: Date?
    public var totalAmount: Double?
    public var createdAt: Date
    public var ticketQuad: ReceiptQuad?
    /// How many articles the ticket itself says it has.
    public var printedArticles: Int?
    public var items: [ReceiptItem]
}

public struct ReceiptItem: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var receiptId: String
    /// Empty for a line a person typed in.
    public var rawText: String
    public var parsedName: String?
    /// The line's total, not each unit's.
    public var parsedPrice: Double?
    public var parsedQuantity: Double?
    public var matchedProductId: String?
    public var matchConfidence: Double?
    public var matchStatus: MatchStatus
    public var matchedProduct: Product?
    /// Empty once a person has decided. Absent from `getAppliedSummary`.
    public var candidates: [MatchCandidate]?
    /// What applying the line wrote. Only `getAppliedSummary` sends them.
    public var stockEntry: StockEntry?
    public var priceRecord: PriceRecord?
}

public struct MatchCandidate: Codable, Hashable, Sendable, Identifiable {
    public var productId: String
    public var name: String
    public var similarity: Double
    public var id: String { productId }
}

/// `receiptItemMatchSchema`: a discriminated union on `action`.
public struct ReceiptItemMatch: TRPCInput {
    public enum Action: Hashable, Sendable {
        case match(productId: String)
        case create(customName: String)
        case skip
    }

    public var receiptItemId: String
    public var action: Action

    public init(receiptItemId: String, action: Action) {
        self.receiptItemId = receiptItemId
        self.action = action
    }

    enum CodingKeys: String, CodingKey { case receiptItemId, action, productId, customName }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(receiptItemId, forKey: .receiptItemId)
        switch action {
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

public struct ConfirmReceiptInput: TRPCInput {
    public var receiptId: String
    public var items: [ReceiptItemMatch]

    public init(receiptId: String, items: [ReceiptItemMatch]) {
        self.receiptId = receiptId
        self.items = items
    }
}

/// `receiptItemRemoveSchema`
public struct ReceiptItemIDInput: TRPCInput {
    public var receiptItemId: String
    public init(receiptItemId: String) { self.receiptItemId = receiptItemId }
}

/// `receiptItemUpdateSchema`. Replaces the line: leaving `price` out clears it.
public struct UpdateReceiptItemInput: TRPCInput {
    public var receiptItemId: String
    public var name: String
    public var price: Double?
    public var quantity: Double

    public init(receiptItemId: String, name: String, price: Double?, quantity: Double) {
        self.receiptItemId = receiptItemId
        self.name = name
        self.price = price
        self.quantity = quantity
    }
}

/// `receiptItemAddSchema`
public struct AddReceiptItemInput: TRPCInput {
    public var receiptId: String
    public var name: String
    public var price: Double?
    public var quantity: Double

    public init(receiptId: String, name: String, price: Double?, quantity: Double) {
        self.receiptId = receiptId
        self.name = name
        self.price = price
        self.quantity = quantity
    }
}

public struct AddedReceiptItem: Codable, Hashable, Sendable, Identifiable {
    public var id: String
}

/// `receiptDetailsSchema`. Every field replaces what is there: a `nil` date or
/// total clears it, and so does naming no shop.
public struct UpdateReceiptDetailsInput: TRPCInput {
    public var receiptId: String
    public var storeId: String?
    public var storeName: String?
    /// A calendar day, as its UTC midnight.
    public var purchaseDate: Date?
    public var totalAmount: Double?

    public static var dateKeys: Set<String> { ["purchaseDate"] }

    public init(receiptId: String, storeId: String? = nil, storeName: String? = nil,
                purchaseDate: Date?, totalAmount: Double?) {
        self.receiptId = receiptId
        self.storeId = storeId
        self.storeName = storeName
        self.purchaseDate = purchaseDate
        self.totalAmount = totalAmount
    }

    enum CodingKeys: String, CodingKey { case receiptId, storeId, storeName, purchaseDate, totalAmount }

    /// By hand because the last two keys are required, `null` included, and the
    /// synthesised one would leave a `nil` out.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(receiptId, forKey: .receiptId)
        try container.encodeIfPresent(storeId, forKey: .storeId)
        try container.encodeIfPresent(storeName, forKey: .storeName)
        try container.encode(purchaseDate, forKey: .purchaseDate)
        try container.encode(totalAmount, forKey: .totalAmount)
    }
}

/// `receipt.readRegion`
public struct RegionReading: Codable, Hashable, Sendable {
    public struct Line: Codable, Hashable, Sendable {
        public var name: String
        /// Absent when none was read.
        public var price: Double?
        public var quantity: Double
    }

    public var text: String
    /// `nil` when no article came of the text.
    public var line: Line?
}

/// `receipt.applyReceipt`
public struct AppliedReceipt: Codable, Hashable, Sendable {
    public var stockEntriesCreated: Int
    public var priceRecordsCreated: Int
}

/// `receipt.getAppliedSummary`
public struct AppliedSummary: Codable, Hashable, Sendable {
    public var receipt: Receipt
    public var itemsAdded: Int
    public var pricesRecorded: Int
    public var linesNotApplied: Int
    public var totalAmount: Double?
    /// The lines that were applied, not every line of the receipt.
    public var items: [ReceiptItem]
}
