/// The Stoky router, procedure by procedure, as typed descriptors.
///
/// Mirrors `stoky/src/server/trpc/router.ts`; the inputs and rows of each
/// router are in the file of its name under `Router/`. The tier comment (Pr
/// protected, H household, W write, A admin) says which roles may call it: a
/// KITCHEN account gets 403 on anything W or A, a MEMBER on anything A.
///
/// `auth.session` is the one left out: it keeps a browser's session alive, and
/// a remembered one is slid by any call.
public enum Procedures {
    public enum Auth {
        public static let register = Procedure<RegisterInput, Registration>("auth.register", .mutation) // public
        public static let me = Procedure<NoInput, Me>("auth.me", .query)                               // Pr
        public static let setSnackbarDuration = Procedure<SnackbarPreference, SnackbarPreference>("auth.setSnackbarDuration", .mutation) // Pr
        public static let listSessions = Procedure<NoInput, [DeviceSession]>("auth.listSessions", .query) // Pr
        public static let endSessions = Procedure<EndSessionsInput, EndedSessions>("auth.endSessions", .mutation) // Pr
        /// Ends every session of the account, the caller's own included: sign
        /// in again with the new password.
        public static let changePassword = Procedure<ChangePasswordInput, Success>("auth.changePassword", .mutation) // Pr
        public static let confirmPassword = Procedure<CurrentPasswordInput, PasswordConfirmation>("auth.confirmPassword", .mutation) // Pr
    }

    public enum Household {
        public static let current = Procedure<NoInput, CurrentHousehold>("household.current", .query)  // Pr
        public static let update = Procedure<UpdateHouseholdInput, StokyAPI.Household>("household.update", .mutation) // A
        public static let members = Procedure<NoInput, [Member]>("household.members", .query)          // A
        public static let addMember = Procedure<AddMemberInput, Member>("household.addMember", .mutation) // A
        public static let updateRole = Procedure<UpdateRoleInput, Member>("household.updateRole", .mutation) // A
        /// Deletes the account.
        public static let removeMember = Procedure<UserIDInput, Success>("household.removeMember", .mutation) // A
        public static let memberSessions = Procedure<UserIDInput, [DeviceSession]>("household.memberSessions", .query) // A
        public static let endMemberSessions = Procedure<EndMemberSessionsInput, EndedSessions>("household.endMemberSessions", .mutation) // A
        public static let endHouseholdSessions = Procedure<CurrentPasswordInput, EndedSessions>("household.endHouseholdSessions", .mutation) // A, OWNER only
        public static let resetMemberPassword = Procedure<ResetMemberPasswordInput, Success>("household.resetMemberPassword", .mutation) // A
        public static let removeMemberTwoFactor = Procedure<RemoveMemberTwoFactorInput, EndedSessions>("household.removeMemberTwoFactor", .mutation) // A
    }

    public enum Product {
        public static let list = Procedure<ProductListInput, ProductPage>("product.list", .query)      // H
        /// With `totalStock`, `stockEntries` (and their location) and the last
        /// five `priceRecords`.
        public static let getById = Procedure<ByID, StokyAPI.Product>("product.getById", .query)       // H
        /// With `totalStock`; `nil` when the household has no such barcode.
        public static let getByBarcode = Procedure<BarcodeInput, StokyAPI.Product?>("product.getByBarcode", .query) // H
        public static let suggestions = Procedure<NoInput, ProductSuggestions>("product.suggestions", .query) // H
        public static let create = Procedure<CreateProductInput, StokyAPI.Product>("product.create", .mutation) // W
        public static let update = Procedure<UpdateProductInput, StokyAPI.Product>("product.update", .mutation) // W
        public static let delete = Procedure<ByID, Success>("product.delete", .mutation)               // A
        /// Looks the barcode up in Open Food Facts and creates the product.
        public static let scanBarcode = Procedure<BarcodeInput, ScanResult>("product.scanBarcode", .mutation) // W
        /// The offline twin of `scanBarcode`; 404 means "no such barcode
        /// anywhere", and the product comes without `totalStock`.
        public static let resolveScan = Procedure<Replayed<BarcodeInput>, ScanResult>("product.resolveScan", .mutation) // W
    }

    public enum Location {
        public static let list = Procedure<NoInput, [StorageLocation]>("location.list", .query)        // H
        /// Roots only, the rest nested in `children`.
        public static let getTree = Procedure<NoInput, [StorageLocation]>("location.getTree", .query)  // H
        public static let create = Procedure<CreateLocationInput, StorageLocation>("location.create", .mutation) // A
        public static let update = Procedure<UpdateLocationInput, StorageLocation>("location.update", .mutation) // A
        public static let delete = Procedure<ByID, Success>("location.delete", .mutation)              // A
    }

    public enum Inventory {
        public static let getStockOverview = Procedure<StockOverviewInput, StockOverview>("inventory.getStockOverview", .query) // H
        public static let addStock = Procedure<Replayed<AddStockInput>, StockEntry>("inventory.addStock", .mutation) // W
        /// H, not W: the kitchen screen's one write. One entry per batch drawn
        /// from, soonest to expire first.
        public static let consumeStock = Procedure<Replayed<ConsumeStockInput>, [StockEntry]>("inventory.consumeStock", .mutation) // H
        public static let adjustStock = Procedure<AdjustStockInput, [StockEntry]>("inventory.adjustStock", .mutation) // W
        public static let getStockHistory = Procedure<StockHistoryInput, StockHistoryPage>("inventory.getStockHistory", .query) // H
        /// Soonest first, today included.
        public static let getExpiringItems = Procedure<ExpiringInput, [DatedBatch]>("inventory.getExpiringItems", .query) // H
        /// Most recently expired first.
        public static let getExpiredItems = Procedure<ExpiredInput, [DatedBatch]>("inventory.getExpiredItems", .query) // H
    }

    public enum Shopping {
        public static let list = Procedure<ShoppingListQuery, [ShoppingList]>("shopping.list", .query) // H
        /// The only read whose items carry their `store`.
        public static let getById = Procedure<ByID, ShoppingList>("shopping.getById", .query)          // H
        public static let create = Procedure<CreateShoppingListInput, ShoppingList>("shopping.create", .mutation) // H
        public static let delete = Procedure<ByID, Success>("shopping.delete", .mutation)              // W
        public static let addItem = Procedure<Replayed<AddShoppingItemInput>, ShoppingItem>("shopping.addItem", .mutation) // H
        public static let updateItem = Procedure<Replayed<UpdateShoppingItemInput>, ShoppingItem>("shopping.updateItem", .mutation) // W
        public static let removeItem = Procedure<Replayed<ByID>, Success>("shopping.removeItem", .mutation) // W
        /// `nil` only when somebody deleted the list while it was being filled.
        public static let generateFromLowStock = Procedure<NoInput, ShoppingList?>("shopping.generateFromLowStock", .mutation) // W
        public static let getBuyList = Procedure<NoInput, [BuyListRow]>("shopping.getBuyList", .query) // H
        /// `nil` until the list has been generated once.
        public static let getAutoList = Procedure<NoInput, ShoppingList?>("shopping.getAutoList", .query) // H
    }

    public enum Receipt {
        public static let upload = Procedure<UploadReceiptInput, StokyAPI.Receipt>("receipt.upload", .mutation) // W
        /// Deletes the lines and reads the photograph again.
        public static let reframe = Procedure<ReceiptRegionInput, Success>("receipt.reframe", .mutation) // W
        public static let getStatus = Procedure<ReceiptIDInput, ReceiptStatusReport>("receipt.getStatus", .query) // H
        /// `data:image/jpeg;base64,…`. W, though it is a query.
        public static let getImage = Procedure<ReceiptIDInput, String>("receipt.getImage", .query)     // W
        public static let getReceiptWithItems = Procedure<ReceiptIDInput, ReceiptWithItems>("receipt.getReceiptWithItems", .query) // H
        public static let confirmItem = Procedure<ReceiptItemMatch, Success>("receipt.confirmItem", .mutation) // W
        public static let updateItem = Procedure<UpdateReceiptItemInput, Success>("receipt.updateItem", .mutation) // W
        public static let removeItem = Procedure<ReceiptItemIDInput, Success>("receipt.removeItem", .mutation) // W
        /// Reads one framed area and writes nothing.
        public static let readRegion = Procedure<ReceiptRegionInput, RegionReading>("receipt.readRegion", .mutation) // W
        public static let addItem = Procedure<AddReceiptItemInput, AddedReceiptItem>("receipt.addItem", .mutation) // W
        public static let updateDetails = Procedure<UpdateReceiptDetailsInput, Success>("receipt.updateDetails", .mutation) // W
        /// Moves the receipt to CONFIRMED, which `confirmItem` does not.
        public static let confirmAll = Procedure<ConfirmReceiptInput, Success>("receipt.confirmAll", .mutation) // W
        public static let applyReceipt = Procedure<ReceiptIDInput, AppliedReceipt>("receipt.applyReceipt", .mutation) // W
        public static let getAppliedSummary = Procedure<ReceiptIDInput, AppliedSummary>("receipt.getAppliedSummary", .query) // H
        public static let list = Procedure<ReceiptListInput, ReceiptPage>("receipt.list", .query)      // H
    }

    public enum Store {
        public static let list = Procedure<StoreQuery, [StokyAPI.Store]>("store.list", .query)         // H
        public static let create = Procedure<CreateStoreInput, StokyAPI.Store>("store.create", .mutation) // A
        public static let update = Procedure<UpdateStoreInput, StokyAPI.Store>("store.update", .mutation) // A
        public static let delete = Procedure<ByID, Success>("store.delete", .mutation)                 // A
    }

    public enum Price {
        /// Oldest first.
        public static let getHistory = Procedure<PriceHistoryInput, [PriceRecord]>("price.getHistory", .query) // H
        /// The last one at each store.
        public static let getLatestPrices = Procedure<ProductIDInput, [PriceRecord]>("price.getLatestPrices", .query) // H
        /// Products with their latest price, or none, in `priceRecords`.
        public static let getProductPrices = Procedure<ProductPricesInput, [StokyAPI.Product]>("price.getProductPrices", .query) // H
    }

    public enum Data {
        /// The payload untouched, to be written to a file as the web does.
        public static let exportHousehold = Procedure<NoInput, JSONValue>("data.exportHousehold", .query) // A
    }

    /// The six mutations the write queue may hold, with their date keys. The
    /// same list as `QUEUEABLE` in `stoky/src/lib/offline/queue.ts`; an op
    /// with any other path is refused at enqueue time.
    public static let queueable: [String: Set<String>] = [
        Inventory.addStock.path: AddStockInput.dateKeys,
        Inventory.consumeStock.path: ConsumeStockInput.dateKeys,
        Shopping.addItem.path: [],
        Shopping.updateItem.path: [],
        Shopping.removeItem.path: [],
        Product.resolveScan.path: [],
    ]
}

// Shared by several routers.
//
// In every row under `Router/`, a field the server may leave out says so in its
// comment; an optional without one is a nullable column. Columns the app does
// not read are not listed: `JSONDecoder` ignores unknown keys.

public struct ByID: TRPCInput {
    public var id: String
    public init(id: String) { self.id = id }
}

/// What a mutation with nothing to return answers.
public struct Success: Codable, Hashable, Sendable {
    public var success: Bool
}
