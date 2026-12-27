// `stoky/src/server/trpc/routers/location.ts` and `validations/inventory.ts`.

public struct StorageLocation: Codable, Hashable, Sendable, Identifiable {
    public struct Count: Codable, Hashable, Sendable {
        public var stockEntries: Int
    }

    public var id: String
    public var name: String
    public var parentId: String?
    /// One level in `list`, `create` and `update`, all of them in `getTree`,
    /// absent from a location inside another row.
    public var children: [StorageLocation]?
    /// How many stock entries name it. Only `list` and `getTree` send it, and
    /// only `getTree` for the children.
    public var count: Count?

    enum CodingKeys: String, CodingKey {
        case id, name, parentId, children
        case count = "_count"
    }
}

/// `storageLocationSchema`
public struct CreateLocationInput: TRPCInput {
    public var name: String
    public var parentId: String?

    public init(name: String, parentId: String? = nil) {
        self.name = name
        self.parentId = parentId
    }
}

/// `updateStorageLocationSchema`. The server has no way to move a location back
/// to the top.
public struct UpdateLocationInput: TRPCInput {
    public var id: String
    public var name: String?
    public var parentId: String?

    public init(id: String, name: String? = nil, parentId: String? = nil) {
        self.id = id
        self.name = name
        self.parentId = parentId
    }
}
