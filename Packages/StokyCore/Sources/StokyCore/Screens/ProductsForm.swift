import Foundation
import Observation
import StokyAPI

/// A product's fields as they are typed, new or being corrected
/// (`src/app/(dashboard)/products/new/page.tsx`,
/// `src/components/products/ProductDetailsForm.tsx`).
public struct ProductForm {
    /// The ones that can be wrong, in the order they are on screen.
    public enum Field: CaseIterable, Sendable { case name, barcode, unit, minStock }

    public var name = ""
    public var barcode = ""
    public var brand = ""
    public var category = ""
    public var unit = "unit"
    public var minStock = ""
    /// Who has the code that was last asked about.
    var holder: Product?
    /// The product being corrected. Its own code is not a clash.
    private let productId: String?

    public init(barcode: String = "") {
        self.barcode = barcode
        productId = nil
    }

    public init(_ product: Product) {
        name = product.name
        barcode = product.barcode ?? ""
        brand = product.brand ?? ""
        category = product.category ?? ""
        unit = product.defaultUnit
        minStock = product.minStock.map(Quantity.number) ?? ""
        productId = product.id
    }

    public var code: String { Self.trimmed(barcode) }

    /// Another product of the household with this code, which only one may have.
    public var takenBy: Product? {
        guard let holder, holder.barcode == code, holder.id != productId else { return nil }
        return holder
    }

    /// What stops it from being saved.
    /// - Parameter page: whose sentences: `products.new` or `products.edit`.
    func problems(in page: String) -> [Field: Phrase] {
        var problems: [Field: Phrase] = [:]
        if Self.trimmed(name).isEmpty { problems[.name] = .web("\(page).errorNameRequired") }
        if let takenBy { problems[.barcode] = .web("\(page).errorBarcodeTaken", ["name": .string(takenBy.name)]) }
        if Self.trimmed(unit).isEmpty { problems[.unit] = .web("\(page).errorUnitRequired") }
        if !Self.trimmed(minStock).isEmpty, Amount.typed(minStock) == nil {
            problems[.minStock] = .web("\(page).errorMinStockInvalid")
        }
        return problems
    }

    /// What is blank is left out: the barcode is unique, and "" would be one.
    var creation: CreateProductInput {
        CreateProductInput(name: Self.trimmed(name), barcode: Self.filled(barcode), brand: Self.filled(brand),
                           category: Self.filled(category), defaultUnit: Self.trimmed(unit), minStock: Amount.typed(minStock))
    }

    /// What is blank is cleared.
    func update(of id: String) -> UpdateProductInput {
        UpdateProductInput(id: id, name: Self.trimmed(name), barcode: .some(Self.filled(barcode)),
                           brand: .some(Self.filled(brand)), category: .some(Self.filled(category)),
                           defaultUnit: Self.trimmed(unit), minStock: .some(Amount.typed(minStock)))
    }

    static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private static func filled(_ text: String) -> String? {
        let text = trimmed(text)
        return text.isEmpty ? nil : text
    }
}

/// Filling that form in and saving it, straight to the server.
@MainActor
@Observable
public final class ProductEditor {
    public enum Lookup: Sendable { case working, notFound, failed }

    /// What the dialog says once the product exists.
    public struct Created: Identifiable {
        public let id = UUID()
        public let sentence: Phrase
    }

    public var form: ProductForm
    public private(set) var problems: [ProductForm.Field: Phrase] = [:]
    /// Counts the submits that were refused, for `FormErrorSummary`.
    public private(set) var refusals = 0
    public private(set) var isSaving = false
    public private(set) var lookup: Lookup?
    public var created: Created?
    private var refusal: Phrase?

    @ObservationIgnored private let original: Product?
    @ObservationIgnored private let pendingScan: UUID?
    @ObservationIgnored private let session: AccountSession

    /// A new product.
    /// - Parameter pendingScan: the queued scan that asked for its name.
    public init(barcode: String = "", pendingScan: UUID? = nil, in session: AccountSession) {
        form = ProductForm(barcode: barcode)
        original = nil
        self.pendingScan = pendingScan
        self.session = session
    }

    public init(_ product: Product, in session: AccountSession) {
        form = ProductForm(product)
        original = product
        pendingScan = nil
        self.session = session
    }

    public var isBusy: Bool { isSaving || lookup == .working }

    public var messages: [Phrase] {
        ProductForm.Field.allCases.compactMap { problems[$0] } + (refusal.map { [$0] } ?? [])
    }

    private var page: String { original == nil ? "products.new" : "products.edit" }

    /// Each time the code changes: whose it is already.
    public func checkBarcode() async {
        problems[.barcode] = nil
        if lookup != .working { lookup = nil }
        // Once it stops changing, not at every digit.
        try? await Task.sleep(for: .milliseconds(300))
        if !Task.isCancelled { await askWhoHasIt() }
    }

    private func askWhoHasIt() async {
        let code = form.code
        guard BarcodeInput.isValid(code) else { return }
        do {
            form.holder = try await session.client.call(Procedures.Product.getByBarcode, BarcodeInput(barcode: code))
        } catch {
            // The server checks again on saving.
            session.report(error)
        }
    }

    /// - Returns: whether it is saved.
    @discardableResult
    public func save() async -> Bool {
        guard !isBusy else { return false }
        refusal = nil
        problems = form.problems(in: page)
        guard problems.isEmpty else {
            refusals += 1
            return false
        }
        isSaving = true
        defer { isSaving = false }
        do {
            if let original {
                _ = try await session.client.call(Procedures.Product.update, form.update(of: original.id))
            } else {
                _ = try await session.client.call(Procedures.Product.create, form.creation)
            }
        } catch {
            switch session.outcome(of: error) {
            case .applied: break
            case .refused(let no): return refuse(.web("\(page).\(refusalKey(no))"))
            case .notSent: return refuse(.writeNotSent)
            case .unknown:
                session.reads.serverChanged()
                return refuse(.writeUnknown)
            }
        }
        session.reads.serverChanged()
        let name = ProductForm.trimmed(form.name)
        if let original {
            session.notices.done(.web("products.edit.saved", ["name": .string(name)])) { [weak session] in
                await session?.restore(original)
            }
        } else {
            exists("products.new.successCreated", name)
        }
        return true
    }

    /// Asks Open Food Facts, which makes the product itself when it knows the
    /// code, and otherwise leaves the form as it was.
    public func lookUp() async {
        let code = form.code
        guard !isBusy, !code.isEmpty else { return }
        refusal = nil
        lookup = .working
        do {
            let found = try await session.client.call(Procedures.Product.scanBarcode, BarcodeInput(barcode: code))
            guard let product = found.product else {
                // About that code, and not about one typed since.
                lookup = form.code == code ? .notFound : nil
                return
            }
            lookup = nil
            if found.source == .local {
                settleScan()
                form.holder = product
                problems[.barcode] = .web("products.new.errorBarcodeTaken", ["name": .string(product.name)])
                refusals += 1
            } else {
                session.reads.serverChanged()
                exists("products.new.successCreatedFromLookup", product.name)
            }
        } catch {
            lookup = .failed
            switch session.outcome(of: error) {
            case .refused, .notSent: break
            case .applied, .unknown:
                // It may have been made: then it has the code, and the form says so.
                session.reads.serverChanged()
                await askWhoHasIt()
            }
        }
    }

    /// "Crear otro producto", and closing the dialog.
    public func startAgain() {
        form = ProductForm()
        problems = [:]
        refusal = nil
        lookup = nil
    }

    private func exists(_ key: String, _ name: String) {
        settleScan()
        created = Created(sentence: .web(key, ["name": .string(name)]))
    }

    private func settleScan() {
        if let pendingScan { session.queue.discard(pendingScan) }
    }

    private func refuse(_ why: Phrase) -> Bool {
        refusal = why
        refusals += 1
        return false
    }

    /// The barcode is all that is unique about a product. The web looks for
    /// "unique constraint", which the server no longer says
    /// (`src/server/trpc/prisma-errors.ts`).
    private func refusalKey(_ no: TRPCError) -> String {
        if no.code == "CONFLICT" { return "errorBarcodeTakenServer" }
        if original != nil, no.code == "NOT_FOUND" { return "errorNotFound" }
        return no.message.lowercased().contains("household") ? "errorNoHousehold" : "errorGeneric"
    }
}

extension AccountSession {
    /// The undo of a correction: the row as it was. It has no undo of its own.
    func restore(_ product: Product) async {
        let failed = Phrase.web("products.edit.undoFailed", ["name": .string(product.name)])
        do {
            _ = try await client.call(Procedures.Product.update, ProductForm(product).update(of: product.id))
        } catch {
            switch outcome(of: error) {
            case .applied: break
            case .refused, .notSent: return notices.failed(failed)
            case .unknown:
                reads.serverChanged()
                return notices.failed(.writeUnknown)
            }
        }
        reads.serverChanged()
        notices.done(.web("products.edit.undone", ["name": .string(product.name)]))
    }
}
