import Foundation
import Observation
import StokyAPI

/// What is typed on the add and consume forms: `inventory/add/page.tsx` and
/// `inventory/consume/page.tsx`, one form with two modes.
public struct InventoryMoveForm {
    /// In the order the summary names them.
    public enum Field: CaseIterable, Sendable { case product, quantity, unit, price, store, note }

    /// False: it consumes, and has no expiry, store or price.
    public let adds: Bool
    public var product: PickedProduct?
    public var quantity = ""
    /// A moment of the chosen day, as the phone's date picker gives it.
    public var expiry: Date?
    public var storeId: String?
    public var price = ""
    public var locationId: String?
    public var note = ""

    /// The product's own until the person writes another, which then stays
    /// whatever product is chosen.
    public var unit: String {
        get { typedUnit ?? product?.defaultUnit ?? "" }
        set { if newValue != unit { typedUnit = newValue } }
    }
    private var typedUnit: String?

    public init(adds: Bool) { self.adds = adds }

    /// `src/lib/validations/bounds.ts` and `amounts.ts`.
    static let largest = 1_000_000.0
    static let longestNote = 1000

    /// Everything the server would refuse, since a queued change is refused
    /// long after the form has gone.
    /// - Parameter available: what is left in the product's unit; nil when it
    ///   is not known for certain.
    public func errors(available: Double?) -> [Field: Phrase] {
        var errors: [Field: Phrase] = [:]
        if product == nil { errors[.product] = say("errorProductRequired") }

        let amount = Self.amount(quantity, places: 3)
        if amount <= 0 { errors[.quantity] = say("errorQuantityRequired") }
        if amount > Self.largest { errors[.quantity] = Self.tooLarge }

        if trimmedUnit.isEmpty {
            errors[.unit] = say("errorUnitRequired")
        } else if let product {
            if let factor = Units.conversion(from: trimmedUnit, to: product.defaultUnit) {
                let moved = Self.rounded(amount * factor, places: 3)
                if errors[.quantity] == nil, moved <= 0 {
                    errors[.quantity] = say("errorQuantityRequired")
                } else if errors[.quantity] == nil, !adds, let available, available < moved {
                    let left = JSONValue.number(max(0, available))
                    // `quantity` is not in the sentence: it is what the unit is counted by.
                    errors[.quantity] = say("errorNotEnoughStock", [
                        "available": left, "quantity": left, "unit": .string(product.defaultUnit)])
                }
            } else {
                // Two, for the unit as a scale: "en unidades".
                errors[.unit] = say("errorUnitMismatch", ["unit": .string(product.defaultUnit), "quantity": 2])
            }
        }

        if adds, !Self.isBlank(price) {
            let paid = Self.amount(price, places: 2)
            if paid <= 0 {
                errors[.price] = say("errorPriceInvalid")
            } else if paid > Self.largest {
                errors[.price] = Self.tooLarge
            } else if storeId == nil {
                errors[.store] = say("errorPriceNeedsStore")
            }
        }
        // As the server counts them.
        if note.utf16.count > Self.longestNote {
            errors[.note] = .app("inventory.noteTooLong")
        }
        return errors
    }

    func addition(of product: PickedProduct) -> AddStockInput {
        let paid = Self.isBlank(price) ? nil : Self.amount(price, places: 2)
        return AddStockInput(
            productId: product.id, quantity: amount, unit: trimmedUnit, expirationDate: expiry.map { Self.calendarDay($0) },
            locationId: locationId, note: sentNote, price: paid,
            // Without a price it records nothing, and a shop deleted before
            // this is sent would have the whole addition refused.
            storeId: paid == nil ? nil : storeId)
    }

    /// `locationId`, not `consumeFromLocationId`, which would check the amount
    /// against that one place and not against the figure on screen.
    func consumption(of product: PickedProduct) -> ConsumeStockInput {
        ConsumeStockInput(productId: product.id, quantity: amount, unit: trimmedUnit, locationId: locationId, note: sentNote)
    }

    var amount: Double { Self.amount(quantity, places: 3) }
    var trimmedUnit: String { unit.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var sentNote: String? { Self.isBlank(note) ? nil : note.trimmingCharacters(in: .whitespacesAndNewlines) }

    private static let tooLarge = Phrase.app("inventory.tooLarge")

    private func say(_ key: String, _ values: [String: JSONValue] = [:]) -> Phrase {
        .web("inventory.\(adds ? "add" : "consume").\(key)", values)
    }

    private static func isBlank(_ text: String) -> Bool { text.allSatisfy(\.isWhitespace) }

    /// Zero for what is not a number, which is refused the same. The keyboard's
    /// decimal mark is a comma in Spanish.
    private static func amount(_ text: String, places: Double) -> Double {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard let value = Double(text), value.isFinite else { return 0 }
        return rounded(value, places: places)
    }

    /// To what the column keeps (`atScale`).
    private static func rounded(_ value: Double, places: Double) -> Double {
        let scale = pow(10, places)
        return (value * scale).rounded() / scale
    }

    /// The day on the phone's calendar, as the server holds one: its UTC midnight.
    static func calendarDay(_ moment: Date, in timeZone: TimeZone = .current) -> Date {
        var here = Calendar(identifier: .gregorian)
        here.timeZone = timeZone
        var stored = Calendar(identifier: .gregorian)
        stored.timeZone = .gmt
        return stored.date(from: here.dateComponents([.year, .month, .day], from: moment))!
    }
}

/// The add or consume screen while it is open: the form, why it was refused,
/// and scan mode, where each code read is an entry saved.
@MainActor
@Observable
public final class InventoryMove {
    public var form: InventoryMoveForm
    public private(set) var errors: [InventoryMoveForm.Field: Phrase] = [:]
    /// Moves at every submit: the page goes back to its top, where the reasons
    /// are, or the next entry begins.
    public private(set) var attempts = 0
    /// Unit, location and note, folded away until asked for or refused.
    public var showsMore = false
    /// The last entry saved by a scan, in words, or "".
    public private(set) var saved = ""
    /// The chosen product as the server has it, for what is left. Consuming only.
    public private(set) var stock: Loader<ByID, Product>?

    @ObservationIgnored private var lastSaved: ContinuousClock.Instant?

    /// How long a scan waits to know what is left.
    static let patience: TimeInterval = 3

    public init(adds: Bool) { form = InventoryMoveForm(adds: adds) }

    /// For the summary, in the form's order.
    public var reasons: [Phrase] { InventoryMoveForm.Field.allCases.compactMap { errors[$0] } }

    // MARK: Filling it in

    public func pick(_ product: PickedProduct?) {
        form.product = product
        guard !form.adds, product?.id != stock?.input.id else { return }
        stock = product.map { Loader(Procedures.Product.getById, ByID(id: $0.id)) }
    }

    /// The complaint is about the two together, so changing either answers it.
    public func priceOrStoreChanged() {
        errors[.price] = nil
        errors[.store] = nil
    }

    /// "Disponible ahora mismo", with what has not been sent taken off.
    public func available(in session: AccountSession, _ text: Quantity.Translate) -> String {
        guard let stock, let product = form.product else { return text("inventory.consume.availableNoProduct", [:]) }
        if let left = left(in: session) { return Quantity.text(left, product.defaultUnit, text) }
        return text(stock.phase == .loading ? "inventory.consume.availableLoading" : "inventory.consume.availableUnknown", [:])
    }

    private func left(in session: AccountSession) -> Double? {
        stock?.value.map { Projection.totalStock(of: $0, pending: session.queue.state.pending) }
    }

    // MARK: Saving it

    public func submit(in session: AccountSession) {
        // The second tap of a double tap would refuse the empty form the first left.
        if let lastSaved, lastSaved.duration(to: .now) < .seconds(1) { return }
        guard save(in: session) != nil else { return }
        lastSaved = .now
        form = InventoryMoveForm(adds: form.adds)
        stock = nil
    }

    /// Scan mode: saves what was read, one of it unless the form says how
    /// many, and keeps the rest of the form for the next.
    /// - Returns: what was saved, in words. Nil when it was refused.
    public func saveScanned(_ product: PickedProduct, in session: AccountSession, _ text: Quantity.Translate) async -> String? {
        pick(product)
        if form.quantity.allSatisfy(\.isWhitespace) { form.quantity = "1" }
        let figure = stock
        await knowWhatIsLeft(session.reads)
        // A hand scanner does not wait: its next code may have taken the form.
        (form.product, stock) = (product, figure)
        // Before saving: the change folds itself on.
        let before = certainlyLeft(in: session)
        let form = form
        guard let sentence = save(in: session) else { return nil }
        self.form.product = nil
        stock = nil
        saved = Self.words(sentence, form, before: before, text)
        return saved
    }

    /// Never for long: a server that is away must not hold the camera, and the
    /// queue settles a consumption that was too much.
    private func knowWhatIsLeft(_ reads: ReadCache) async {
        guard let stock else { return }
        let (known, answer) = AsyncStream.makeStream(of: Void.self)
        Task { await stock.load(from: reads); answer.finish() }
        let limit = Task { await reads.pause(Self.patience); answer.finish() }
        for await _ in known {}
        limit.cancel()
    }

    /// Nil too for a figure that could not be refreshed: somebody else may have
    /// added since, and refusing what was really used would lose it.
    private func certainlyLeft(in session: AccountSession) -> Double? {
        stock?.couldNotRefresh == true ? nil : left(in: session)
    }

    /// The sentence it was queued with. Nil when the form is refused, or when
    /// the queue is full, which the banner at the top says.
    private func save(in session: AccountSession) -> Phrase? {
        attempts += 1
        errors = form.errors(available: certainlyLeft(in: session))
        if errors[.unit] != nil || errors[.note] != nil { showsMore = true }
        guard errors.isEmpty, let product = form.product else { return nil }
        let label = Phrase.web(form.adds ? "offline.addedStock" : "offline.usedUp", [
            "quantity": .number(form.amount), "unit": .string(form.trimmedUnit), "name": .string(product.name)])
        let change = form.adds
            ? session.write(Procedures.Inventory.addStock, form.addition(of: product), label.key, label.values)
            : session.write(Procedures.Inventory.consumeStock, form.consumption(of: product), label.key, label.values)
        return change == nil ? nil : label
    }

    /// `successBody`; without its "Quedan…" when that is not known.
    private static func words(_ sentence: Phrase, _ form: InventoryMoveForm, before: Double?, _ text: Quantity.Translate) -> String {
        var words = sentence.arguments(text)
        if form.adds { return text("inventory.add.successBody", words) }
        guard let before, let unit = form.product?.defaultUnit,
              let factor = Units.conversion(from: form.trimmedUnit, to: unit) else { return text(sentence.key, words) }
        let left = ((before - form.amount * factor) * 1000).rounded() / 1000
        words["left"] = Quantity.number(left)
        words["leftUnit"] = Quantity.unit(unit, count: left, text)
        return text("inventory.consume.successBody", words)
    }
}
