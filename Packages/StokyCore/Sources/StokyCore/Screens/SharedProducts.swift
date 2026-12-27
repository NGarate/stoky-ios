import Foundation
import StokyAPI

/// What choosing a product hands back (`PickedProduct` in
/// `src/components/inventory/ProductPicker.tsx`).
public struct PickedProduct: Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let brand: String?
    public let defaultUnit: String
    public let barcode: String?

    public init(_ product: Product) {
        id = product.id
        name = product.name
        brand = product.brand
        defaultUnit = product.defaultUnit
        barcode = product.barcode
    }
}

/// What the product menu offers.
public struct ProductChoices {
    public let products: [PickedProduct]
    /// As the list has it, which may be newer.
    public let chosen: PickedProduct?
    /// The product whose code is what is written in the search. A hand scanner is
    /// a keyboard: its one product is the answer, not an option among others.
    public let exactMatch: PickedProduct?

    /// - Parameter chosen: shown also when the search leaves it out.
    public init(_ listed: [Product], chosen: PickedProduct?, search: String) {
        let listed = listed.map(PickedProduct.init)
        let inList = listed.first { $0.id == chosen?.id }
        self.chosen = inList ?? chosen
        products = inList == nil ? [chosen].compactMap(\.self) + listed : listed
        let code = search.trimmingCharacters(in: .whitespacesAndNewlines)
        exactMatch = code.isEmpty ? nil : products.first { $0.barcode == code }
    }
}

public enum ProductCreation: Equatable, Sendable {
    case created(PickedProduct)
    case failed(Phrase)
}

extension AccountSession {
    public func createProduct(_ input: CreateProductInput) async -> ProductCreation {
        do {
            let product = try await client.call(Procedures.Product.create, input)
            reads.serverChanged()
            return .created(PickedProduct(product))
        } catch {
            switch outcome(of: error) {
            case .refused: return .failed(.web("products.scanPick.createFailed"))
            case .notSent: return .failed(.writeNotSent)
            case .applied, .unknown:
                reads.serverChanged()
                // A code tells whether it was created; a name alone does not.
                if let code = input.barcode, let product = try? await product(withCode: code) { return .created(product) }
                return .failed(.writeUnknown)
            }
        }
    }

    /// Puts a code on a product, in place of the one it had.
    public func saveCode(_ code: String, on product: PickedProduct) async -> (isSaved: Bool, note: Phrase) {
        let saved = Phrase.web("products.scanPick.assignSaved", ["code": .string(code), "name": .string(product.name)])
        do {
            _ = try await client.call(Procedures.Product.update, UpdateProductInput(id: product.id, barcode: .some(code)))
            reads.serverChanged()
            return (true, saved)
        } catch {
            switch outcome(of: error) {
            case .applied:
                reads.serverChanged()
                return (true, saved)
            case .refused: return (false, .web("products.scanPick.assignFailed"))
            case .notSent: return (false, .writeNotSent)
            case .unknown:
                reads.serverChanged()
                return (false, .writeUnknown)
            }
        }
    }

    func product(withCode code: String) async throws -> PickedProduct? {
        try await client.call(Procedures.Product.getByBarcode, BarcodeInput(barcode: code)).map(PickedProduct.init)
    }
}
