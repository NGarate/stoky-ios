// `stoky/src/server/trpc/routers/store.ts` and `validations/store.ts`.

public struct Store: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var address: String?
}

/// `storeQuerySchema`. No cursor: 100 is all there is.
public struct StoreQuery: TRPCInput {
    public var search: String?
    public var limit: Int

    public init(search: String? = nil, limit: Int = 100) {
        self.search = search
        self.limit = limit
    }
}

/// `storeSchema`
public struct CreateStoreInput: TRPCInput {
    public var name: String
    public var address: String?

    public init(name: String, address: String? = nil) {
        self.name = name
        self.address = address
    }
}

/// `updateStoreSchema`. An empty address is how one is cleared.
public struct UpdateStoreInput: TRPCInput {
    public var id: String
    public var name: String?
    public var address: String?

    public init(id: String, name: String? = nil, address: String? = nil) {
        self.id = id
        self.name = name
        self.address = address
    }
}
