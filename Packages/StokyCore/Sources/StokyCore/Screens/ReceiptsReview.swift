import Foundation
import Observation
import StokyAPI

// MARK: What the server's receipt says

extension MatchStatus {
    /// Has a person dealt with the line? `src/lib/receipts.ts`.
    public var isReviewed: Bool {
        switch self {
        case .userConfirmed, .userCreated, .skipped: true
        case .pending, .autoMatched: false
        }
    }
}

extension ReceiptItem {
    public var lineName: String { parsedName.flatMap { $0.isEmpty ? nil : $0 } ?? rawText }

    /// "1,95 € × 2". Nil when no price was read.
    public func priceText(locale: Locale = .current) -> String? {
        parsedPrice.map { price in
            let money = Money.text(price, Money.defaultCurrency, locale: locale)
            guard let quantity = parsedQuantity, quantity > 1 else { return money }
            return "\(money) × \(Quantity.number(quantity))"
        }
    }

    /// The product the matcher is sure enough of to name.
    public var recognised: String? {
        guard let matchConfidence, matchConfidence >= 0.7 else { return nil }
        return matchedProduct?.name
    }
}

/// `src/app/(dashboard)/receipts/[id]/review/page.tsx`
extension ReceiptWithItems {
    /// The shop, the day and the total, under the title.
    public func intro(_ text: Quantity.Translate, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        [receiptStoreName(store, text),
         purchaseDate.map { Dates.day($0, .long, isCalendarDay: true, locale: locale, timeZone: timeZone) },
         totalAmount.map { Money.text($0, Money.defaultCurrency, locale: locale) }]
            .compactMap(\.self).joined(separator: " • ")
    }

    /// As a ticket counts its articles: four of one are four, a weighed one is one.
    var unitsRead: Int {
        items.reduce(0) { sum, item in sum + (item.parsedQuantity.flatMap { Int(exactly: $0) } ?? 1) }
    }

    /// The ticket's own count says a line is missing or extra. Some print
    /// articles and some print lines, so neither is wrong.
    public func countWarning(_ text: Quantity.Translate) -> String? {
        guard let printedArticles, printedArticles != unitsRead, printedArticles != items.count else { return nil }
        return text("receipts.countOff", ["printed": printedArticles, "read": unitsRead])
    }

    var pendingItems: Int { items.count { !$0.matchStatus.isReviewed } }

    /// What is left to do, in a sentence.
    public func progress(_ text: Quantity.Translate) -> String {
        if status == .failed { return text("receipts.line.failedIntro", [:]) }
        return pendingItems == 0 ? text("receipts.allReviewed", [:]) : text("receipts.pendingItems", ["count": pendingItems])
    }

    /// A confirmed one whatever its lines say: applying is the step left. Never a
    /// failed one, which with no lines has nothing pending either.
    public var canFinish: Bool { status == .confirmed || status == .needsReview && pendingItems == 0 }

    var decisions: [ReceiptItemMatch] {
        items.map { item in
            ReceiptItemMatch(receiptItemId: item.id, action: item.matchedProductId.map { .match(productId: $0) } ?? .skip)
        }
    }
}

// MARK: What a person types

/// A line as it is typed (`ReceiptLineForm.tsx`).
public struct ReceiptsLineDraft: Equatable, Sendable {
    public var name = ""
    public var price = ""
    public var quantity = "1"

    public init() {}

    init(_ item: ReceiptItem) {
        name = item.lineName
        price = item.parsedPrice.map(Quantity.number) ?? ""
        quantity = item.parsedQuantity.map(Quantity.number) ?? "1"
    }

    struct Line: Equatable {
        var name: String
        /// The line's total. Nil clears it.
        var price: Double?
        var quantity: Double
    }

    /// Nil while the server would refuse it (`receiptLineSchema`).
    var line: Line? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.utf16.count <= 200, let quantity = receiptAmount(quantity, places: 3) else { return nil }
        if price.trimmingCharacters(in: .whitespaces).isEmpty { return Line(name: name, price: nil, quantity: quantity) }
        return receiptAmount(price, places: 2).map { Line(name: name, price: $0, quantity: quantity) }
    }

    public var isValid: Bool { line != nil }
}

/// The date and the total as they are typed (`ReceiptDetailsForm.tsx`). The shop
/// is the shared selector's.
public struct ReceiptsDetailsDraft: Equatable, Sendable {
    /// A calendar day, as its UTC midnight.
    public var date: Date?
    public var total: String

    init(_ receipt: ReceiptWithItems) {
        date = receipt.purchaseDate
        total = receipt.totalAmount.map(Quantity.number) ?? ""
    }

    /// Today, for a receipt that has no date yet.
    public static func today(_ now: Date = Date(), in timeZone: TimeZone = .current) -> Date {
        var here = Calendar(identifier: .gregorian)
        here.timeZone = timeZone
        return utc.date(from: here.dateComponents([.year, .month, .day], from: now))!
    }

    private static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }

    public var isValid: Bool { isBlank || receiptAmount(total, places: 2) != nil }
    private var isBlank: Bool { total.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Nil while the server would refuse it. Everything is sent and replaces
    /// what is there, so what is empty is cleared.
    func input(_ receiptId: String, storeId: String?, storeName: String?) -> UpdateReceiptDetailsInput? {
        guard isValid else { return nil }
        return UpdateReceiptDetailsInput(receiptId: receiptId, storeId: storeId, storeName: storeName,
                                         purchaseDate: date.map { Self.utc.startOfDay(for: $0) },
                                         totalAmount: receiptAmount(total, places: 2))
    }
}

/// An amount as typed, with a comma or a point, as its column will hold it.
/// Nil for what the server refuses (`src/lib/validations/amounts.ts`).
private func receiptAmount(_ typed: String, places: Int) -> Double? {
    let text = typed.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
    guard let value = Double(text), value <= 1_000_000 else { return nil }
    let scale = pow(10, Double(places))
    let kept = (value * scale).rounded() / scale
    return kept > 0 ? kept : nil
}

/// Where one line's card is (`ReviewCard.tsx`).
public struct ReceiptsCard: Equatable, Sendable {
    public enum Step: Sendable { case deciding, creating, correcting }

    public struct Choice: Identifiable, Equatable, Sendable {
        public let id: String
        public let name: String
    }

    public internal(set) var step = Step.deciding
    public var draft = ReceiptsLineDraft()
    /// The product the packet in hand turned out to be.
    private var scanned: Choice?
    private var chosen: String?

    /// The scanned one first: a code is a surer answer than the receipt's words.
    public func choices(for item: ReceiptItem) -> [Choice] {
        let suggested = (item.candidates ?? []).map { Choice(id: $0.productId, name: $0.name) }
        guard let scanned, !suggested.contains(where: { $0.id == scanned.id }) else { return suggested }
        return [scanned] + suggested
    }

    public func selected(for item: ReceiptItem) -> String? { chosen ?? item.matchedProductId }

    public mutating func choose(_ productId: String) { chosen = productId }

    public mutating func found(_ productId: String, named name: String) {
        scanned = Choice(id: productId, name: name)
        chosen = productId
    }

    public mutating func create() { step = .creating }

    public mutating func correct(_ item: ReceiptItem) {
        draft = ReceiptsLineDraft(item)
        step = .correcting
    }

    public mutating func stop() { step = .deciding }

    /// What was picked was picked from the old name.
    mutating func corrected(from old: String?, to new: String) {
        if new != old { chosen = nil }
        stop()
    }
}

// MARK: The review

/// The review of one receipt, step by step. Made by its screen and gone with it.
@MainActor
@Observable
public final class ReceiptsReview {
    /// What is on its way: its buttons wait for it.
    public enum Write: Hashable, Sendable {
        case line(String), newLine, details, finish
    }

    public let receiptId: String
    public let receipt: Loader<ReceiptIDInput, ReceiptWithItems>
    public let reading: ReceiptsReading
    public private(set) var sending: Set<Write> = []
    /// Nil while the form is closed.
    public var newLine: ReceiptsLineDraft?
    public var details: ReceiptsDetailsDraft?
    private var cards: [String: ReceiptsCard] = [:]

    public convenience init(receiptId: String) {
        self.init(receiptId: receiptId, reading: ReceiptsReading(receiptId: receiptId))
    }

    init(receiptId: String, reading: ReceiptsReading) {
        self.receiptId = receiptId
        self.reading = reading
        receipt = Loader(Procedures.Receipt.getReceiptWithItems, ReceiptIDInput(receiptId: receiptId))
    }

    public subscript(card itemId: String) -> ReceiptsCard {
        get { cards[itemId] ?? ReceiptsCard() }
        set { cards[itemId] = newValue }
    }

    /// Nothing changes under a receipt that is being applied.
    public func isBusy(_ write: Write) -> Bool { sending.contains(write) || sending.contains(.finish) }

    // MARK: Being read

    public var isBeingRead: Bool { receipt.value.map { !$0.status.isSettled } ?? false }

    /// Until its lines are here, or the task that runs this is cancelled.
    public func followReading(in session: AccountSession) async {
        guard isBeingRead else { return }
        _ = await reading.follow(in: session)
        // Also when it stopped for a reason of its own: the receipt's own read
        // says why.
        if !Task.isCancelled { await receipt.refresh() }
    }

    // MARK: Its lines

    public func decide(_ item: ReceiptItem, _ action: ReceiptItemMatch.Action, in session: AccountSession) async {
        if await send(.line(item.id), Procedures.Receipt.confirmItem, ReceiptItemMatch(receiptItemId: item.id, action: action),
                      failing: "receipts.confirmItemFailed", in: session) {
            self[card: item.id].stop()
        }
    }

    /// With what its card has typed.
    public func correct(_ item: ReceiptItem, in session: AccountSession) async {
        guard let line = self[card: item.id].draft.line else { return }
        let input = UpdateReceiptItemInput(receiptItemId: item.id, name: line.name, price: line.price, quantity: line.quantity)
        if await send(.line(item.id), Procedures.Receipt.updateItem, input, failing: "receipts.line.saveFailed", in: session) {
            self[card: item.id].corrected(from: item.parsedName, to: line.name)
        }
    }

    /// The undo adds it again as it read; the decision on its product is not
    /// put back.
    public func remove(_ item: ReceiptItem, in session: AccountSession) async {
        guard await send(.line(item.id), Procedures.Receipt.removeItem, ReceiptItemIDInput(receiptItemId: item.id),
                         failing: "receipts.line.removeFailed", in: session) else { return }
        cards[item.id] = nil
        let again = AddReceiptItemInput(receiptId: receiptId, name: item.lineName,
                                        price: item.parsedPrice.flatMap { $0 > 0 ? $0 : nil },
                                        quantity: item.parsedQuantity.flatMap { $0 > 0 ? $0 : nil } ?? 1)
        session.notices.done(.web("receipts.line.removed")) { [weak session] in
            _ = await session?.sendReceipt(Procedures.Receipt.addItem, again, failing: "receipts.line.addFailed")
        }
    }

    public func addLine(in session: AccountSession) async {
        guard let line = newLine?.line else { return }
        let input = AddReceiptItemInput(receiptId: receiptId, name: line.name, price: line.price, quantity: line.quantity)
        if await send(.newLine, Procedures.Receipt.addItem, input, failing: "receipts.line.addFailed", in: session) {
            newLine = nil
        }
    }

    // MARK: What it says of itself

    public func editDetails() { details = receipt.value.map(ReceiptsDetailsDraft.init) }

    public func saveDetails(storeId: String?, storeName: String?, in session: AccountSession) async {
        guard let input = details?.input(receiptId, storeId: storeId, storeName: storeName) else { return }
        if await send(.details, Procedures.Receipt.updateDetails, input, failing: "receipts.details.saveFailed", in: session) {
            details = nil
        }
    }

    // MARK: The end

    /// Confirms what is not confirmed yet, then applies: only the second moves
    /// stock, and it takes nothing that the first did not.
    /// - Returns: whether it is in the inventory now.
    public func finish(in session: AccountSession) async -> Bool {
        guard let value = receipt.value, value.canFinish, sending.isEmpty else { return false }
        sending.insert(.finish)
        defer { sending.remove(.finish) }
        if value.status != .confirmed {
            guard await session.sendReceipt(Procedures.Receipt.confirmAll,
                                            ConfirmReceiptInput(receiptId: receiptId, items: value.decisions),
                                            failing: "receipts.confirmAllFailed") else {
                await receipt.refresh()
                return false
            }
        }
        if await session.sendReceipt(Procedures.Receipt.applyReceipt, ReceiptIDInput(receiptId: receiptId),
                                     failing: "receipts.applyFailed") { return true }
        // Confirmed, with only this left to do; or applied, and nobody heard.
        await receipt.refresh()
        return false
    }

    /// Its buttons come back once what it changed is on screen, so that nobody
    /// presses again for not seeing it.
    private func send<Input, Output>(_ write: Write, _ procedure: Procedure<Input, Output>, _ input: Input,
                                     failing: String, in session: AccountSession) async -> Bool {
        guard !isBusy(write) else { return false }
        sending.insert(write)
        defer { sending.remove(write) }
        let isDone = await session.sendReceipt(procedure, input, failing: failing)
        await receipt.refresh()
        return isDone
    }
}

extension AccountSession {
    /// One write, once. Says why when it did not happen.
    /// - Returns: whether it is saved.
    func sendReceipt<Input, Output>(_ procedure: Procedure<Input, Output>, _ input: Input, failing: String) async -> Bool {
        var isSaved = true
        do {
            _ = try await client.call(procedure, input)
        } catch {
            switch outcome(of: error) {
            case .applied: break
            case .refused:
                notices.failed(.web(failing))
                isSaved = false
            case .notSent:
                notices.failed(.writeNotSent)
                return false
            case .unknown:
                notices.failed(.writeUnknown)
                isSaved = false
            }
        }
        // After a refusal too: another device may have changed it first.
        reads.serverChanged()
        return isSaved
    }
}
