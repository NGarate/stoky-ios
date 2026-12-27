import Foundation
import Observation
import StokyAPI

/// What is really there, typed as a total and sent as the difference
/// (`src/app/(dashboard)/products/[id]/adjust/page.tsx`).
@MainActor
@Observable
public final class StockAdjustment {
    public enum Field: CaseIterable, Sendable { case actual, reason }

    public var actual = ""
    public var reason = ""
    public private(set) var problems: [Field: Phrase] = [:]
    /// Counts the submits that were refused, for `FormErrorSummary`.
    public private(set) var refusals = 0
    public private(set) var isSaving = false
    private var refusal: Phrase?

    public init() {}

    public var messages: [Phrase] {
        Field.allCases.compactMap { problems[$0] } + (refusal.map { [$0] } ?? [])
    }

    /// - Parameter product: as it is on screen. Its stock is what the count is
    ///   against, and the server refuses it if that is no longer so.
    /// - Returns: whether it is saved.
    public func save(_ product: Product, in session: AccountSession) async -> Bool {
        guard !isSaving, let stock = product.totalStock else { return false }
        let reason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        let counted = Amount.typed(actual)
        let difference = Amount.kept((counted ?? 0) - stock)

        refusal = nil
        problems = [:]
        if counted == nil {
            problems[.actual] = .web("products.adjust.errorActualInvalid")
        } else if difference == 0 {
            problems[.actual] = .web("products.adjust.errorSame")
        }
        if reason.isEmpty { problems[.reason] = .web("products.adjust.errorReasonRequired") }
        guard problems.isEmpty else {
            refusals += 1
            return false
        }

        isSaving = true
        defer { isSaving = false }
        do {
            _ = try await session.client.call(Procedures.Inventory.adjustStock, AdjustStockInput(
                productId: product.id, quantity: difference, unit: product.defaultUnit, reason: reason, expectedStock: stock))
        } catch {
            switch session.outcome(of: error) {
            case .applied: break
            case .refused(let no): return refuse(.web("products.adjust.\(Self.refusalKey(no.message))"), session)
            case .notSent: return refuse(.writeNotSent, session)
            case .unknown: return refuse(.writeUnknown, session)
            }
        }
        session.notices.done(.web("products.adjust.saved", [
            "name": .string(product.name), "stock": .number(Amount.kept(stock + difference)), "unit": .string(product.defaultUnit),
        ]))
        session.reads.serverChanged()
        return true
    }

    /// Whatever the reason, the next count starts from what the server has now.
    private func refuse(_ why: Phrase, _ session: AccountSession) -> Bool {
        refusal = why
        refusals += 1
        session.reads.serverChanged()
        return false
    }

    /// `serverErrorKey`, there.
    private static func refusalKey(_ message: String) -> String {
        let message = message.lowercased()
        if message.contains("stock changed") { return "errorStockChanged" }
        if message.contains("product not found") { return "errorNotFound" }
        return message.contains("household") ? "errorNoHousehold" : "errorGeneric"
    }
}
