import Foundation

// `stoky/src/server/trpc/routers/price.ts` and `validations/price.ts`.

public struct PriceRecord: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var productId: String
    public var storeId: String
    /// What was paid for `quantity`, not for each.
    public var price: Double
    public var currency: String
    public var unit: String
    public var quantity: Double
    public var recordedAt: Date
    public var receiptId: String?
    public var store: Store
    /// For one of the product's unit. Absent from `product.getById` and
    /// `receipt.getAppliedSummary`.
    public var unitPrice: Double?
}

/// `priceHistorySchema`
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

public struct ProductPricesInput: TRPCInput {
    public var search: String?
    public var limit: Int

    public init(search: String? = nil, limit: Int = 50) {
        self.search = search
        self.limit = limit
    }
}
