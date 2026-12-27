import Foundation
import StokyAPI

/// One product as its screen shows it (`src/app/(dashboard)/products/[id]/page.tsx`).
public struct ProductDetail {
    /// A shelf, or the lack of one, with what is left there.
    public struct Shelf: Identifiable, Equatable {
        /// The location's; empty for what was put away without one.
        public let id: String
        public let name: String?
        public internal(set) var quantity: Double
    }

    /// With what has not been sent yet folded on.
    public let total: Double
    public let state: Stock.State
    /// The fullest first.
    public let shelves: [Shelf]
    /// What is left of something that goes off, the soonest first.
    public let batches: [StockEntry]
    /// The server refuses to delete anything that has been used.
    public let hasStockHistory: Bool

    public init(_ product: Product, pending: [QueuedOperation]) {
        let entries = product.stockEntries ?? []
        total = Projection.totalStock(of: product, pending: pending)
        state = Stock.state(total: total, minStock: product.minStock)
        hasStockHistory = !entries.isEmpty

        var shelves: [Shelf] = []
        for entry in entries {
            guard let remaining = entry.remaining, remaining > 0 else { continue }
            let id = entry.locationId ?? ""
            if let index = shelves.firstIndex(where: { $0.id == id }) {
                shelves[index].quantity = Amount.kept(shelves[index].quantity + remaining)
            } else {
                shelves.append(Shelf(id: id, name: entry.location?.name, quantity: remaining))
            }
        }
        self.shelves = shelves.sorted { $0.quantity > $1.quantity }
        batches = entries.filter { $0.expirationDate != nil && ($0.remaining ?? 0) > 0 }
            .sorted { $0.expirationDate! < $1.expirationDate! }
    }
}

/// Amounts as they are typed and as the server keeps them.
enum Amount {
    /// Zero or more, with either decimal separator. Nil for anything else.
    static func typed(_ text: String) -> Double? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard let value = Double(text), value.isFinite, value >= 0 else { return nil }
        return value
    }

    /// Three decimals (`QUANTITY_PLACES`), without the crumbs of adding doubles.
    static func kept(_ value: Double) -> Double { (value * 1000).rounded() / 1000 }
}

extension Rating.Word {
    public var key: String { "products.rating.word\(rawValue.capitalized)" }

    public var tone: Tone {
        switch self {
        case .excellent, .good: .ok
        case .poor: .neutral
        case .bad: .danger
        }
    }
}

extension Rating.AdditiveRisk {
    public var key: String { "products.rating.risk\(rawValue.capitalized)" }
}

extension Rating {
    /// Where the data comes from and where to add it. The licence asks for it
    /// in every state.
    public static func source(barcode: String?) -> URL {
        let site = URL(string: "https://world.openfoodfacts.org")!
        guard let barcode, !barcode.isEmpty else { return site }
        return site.appending(component: "product").appending(component: barcode)
    }
}

/// What a tap does there.
extension AccountSession {
    /// One more or one less: a purchase or a consumption of one, never a new
    /// total, so the history says what happened.
    public func step(_ product: Product, by direction: StockStep) {
        let label: [String: JSONValue] = ["quantity": 1, "unit": .string(product.defaultUnit), "name": .string(product.name)]
        switch direction {
        case .add:
            write(Procedures.Inventory.addStock,
                  AddStockInput(productId: product.id, quantity: 1, unit: product.defaultUnit), "offline.addedStock", label)
        case .remove:
            write(Procedures.Inventory.consumeStock,
                  ConsumeStockInput(productId: product.id, quantity: 1, unit: product.defaultUnit), "offline.usedUp", label)
        }
    }

    /// - Returns: why it is still there. Nil when it has gone.
    public func delete(_ product: Product) async -> Phrase? {
        do {
            _ = try await client.call(Procedures.Product.delete, ByID(id: product.id))
        } catch {
            switch outcome(of: error) {
            case .applied: break
            case .refused(let no):
                let isUsed = no.message.lowercased().contains("still has")
                return .web(isUsed ? "products.detail.deleteConflict" : "products.detail.deleteFailed")
            case .notSent: return .writeNotSent
            case .unknown:
                reads.serverChanged()
                return .writeUnknown
            }
        }
        reads.serverChanged()
        notices.done(.web("products.detail.deletedBody", ["name": .string(product.name)]))
        return nil
    }
}

public enum StockStep: Sendable { case add, remove }
