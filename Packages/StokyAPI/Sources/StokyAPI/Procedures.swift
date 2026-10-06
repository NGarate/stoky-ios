import Foundation

/// The Stoky router, procedure by procedure, as typed descriptors.
///
/// Mirrors `stoky/src/server/trpc/router.ts` and its routers. The tier
/// comment (Pr protected, H household, W write, A admin) says which roles may
/// call it; a KITCHEN device gets 403 on anything W or A, and the app hides
/// those actions rather than letting a tap be refused.
///
/// Only the procedures the first releases read are typed. Adding one is a
/// one-line descriptor plus, when it is new, a model in `Models.swift`.
public enum Procedures {
    public enum Auth {
        public static let register = Procedure<RegisterInput, Me>("auth.register", .mutation)           // public
        public static let me = Procedure<NoInput, Me>("auth.me", .query)                               // Pr
        public static let revokeMySessions = Procedure<NoInput, JSONValue>("auth.revokeMySessions", .mutation) // Pr
    }

    public enum Household {
        public static let current = Procedure<NoInput, CurrentHousehold>("household.current", .query)  // Pr
    }

    public enum Product {
        public static let list = Procedure<ProductListInput, ProductPage>("product.list", .query)      // H
        public static let getById = Procedure<ByID, JSONValue>("product.getById", .query)              // H
        public static let getByBarcode = Procedure<BarcodeInput, StokyAPI.Product?>("product.getByBarcode", .query) // H
        public static let searchByName = Procedure<ProductSearchInput, [StokyAPI.Product]>("product.searchByName", .query) // H
        public static let create = Procedure<CreateProductInput, StokyAPI.Product>("product.create", .mutation) // W
        public static let scanBarcode = Procedure<BarcodeInput, ScanResult>("product.scanBarcode", .mutation) // W
        /// The offline twin of `scanBarcode`; 404 means "no such barcode anywhere".
        public static let resolveScan = Procedure<Replayed<BarcodeInput>, ScanResult>("product.resolveScan", .mutation) // W
    }

    public enum Location {
        public static let list = Procedure<NoInput, [StorageLocation]>("location.list", .query)        // H
    }

    public enum Inventory {
        public static let getStockOverview = Procedure<StockOverviewInput, StockOverview>("inventory.getStockOverview", .query) // H
        public static let addStock = Procedure<Replayed<AddStockInput>, StockEntry>("inventory.addStock", .mutation) // W
        /// H, not W: the kitchen screen's one write.
        public static let consumeStock = Procedure<Replayed<ConsumeStockInput>, StockEntry>("inventory.consumeStock", .mutation) // H
        public static let adjustStock = Procedure<AdjustStockInput, StockEntry>("inventory.adjustStock", .mutation) // W
        public static let getStockHistory = Procedure<StockHistoryInput, StockHistoryPage>("inventory.getStockHistory", .query) // H
        public static let getExpiringItems = Procedure<ExpiringInput, [StockEntry]>("inventory.getExpiringItems", .query) // H
    }

    public enum Shopping {
        public static let list = Procedure<ShoppingListQuery, [ShoppingList]>("shopping.list", .query) // H
        public static let getById = Procedure<ByID, ShoppingList>("shopping.getById", .query)          // H
        public static let create = Procedure<CreateShoppingListInput, ShoppingList>("shopping.create", .mutation) // H
        public static let addItem = Procedure<Replayed<AddShoppingItemInput>, ShoppingItem>("shopping.addItem", .mutation) // H
        public static let updateItem = Procedure<Replayed<UpdateShoppingItemInput>, ShoppingItem>("shopping.updateItem", .mutation) // W
        public static let removeItem = Procedure<Replayed<ByID>, JSONValue>("shopping.removeItem", .mutation) // W
        public static let getBuyList = Procedure<NoInput, [BuyListRow]>("shopping.getBuyList", .query) // H
        public static let generateFromLowStock = Procedure<NoInput, ShoppingList>("shopping.generateFromLowStock", .mutation) // W
    }

    public enum Receipt {
        public static let upload = Procedure<UploadReceiptInput, StokyAPI.Receipt>("receipt.upload", .mutation) // W
        public static let getStatus = Procedure<ReceiptIDInput, ReceiptStatusReport>("receipt.getStatus", .query) // H
        public static let getReceiptWithItems = Procedure<ReceiptIDInput, ReceiptWithItems>("receipt.getReceiptWithItems", .query) // H
        public static let confirmItem = Procedure<ConfirmReceiptItemInput, JSONValue>("receipt.confirmItem", .mutation) // W
        public static let applyReceipt = Procedure<ReceiptIDInput, JSONValue>("receipt.applyReceipt", .mutation) // W
        public static let list = Procedure<ReceiptListInput, ReceiptPage>("receipt.list", .query)      // H
    }

    public enum Store {
        public static let list = Procedure<StoreQuery, [StokyAPI.Store]>("store.list", .query)          // H
    }

    public enum Price {
        public static let getHistory = Procedure<PriceHistoryInput, [PriceRecord]>("price.getHistory", .query) // H
        public static let getLatestPrices = Procedure<ProductIDInput, JSONValue>("price.getLatestPrices", .query) // H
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
