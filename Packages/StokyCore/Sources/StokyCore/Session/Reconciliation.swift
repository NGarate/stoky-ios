import Foundation
import Observation
import StokyAPI

/// The question a refused consumption becomes, how much is there now, and its
/// answer as an adjustment: `stoky/src/components/offline/ReconcileDialog.tsx`.
@MainActor
@Observable
public final class Reconciliation {
    public enum Failure: Sendable {
        /// What the server holds could not be read.
        case notLoaded
        case notSaved
    }

    /// As the person types it.
    public var counted = ""
    public private(set) var product: Product?
    public private(set) var failure: Failure?
    public private(set) var isSaving = false
    /// The change has its answer and has left the queue.
    public private(set) var isDone = false

    @ObservationIgnored private let session: AccountSession
    @ObservationIgnored private let change: FailedOperation

    public init(_ change: FailedOperation, in session: AccountSession) {
        self.change = change
        self.session = session
    }

    /// The refused consumption, for the sentence that explains it.
    public var refused: Phrase {
        let input = change.operation.input
        return .web("offline.reconcileBody", [
            "quantity": input["quantity"] ?? 0,
            "unit": input["unit"] ?? "",
            "name": product.map { .string($0.name) } ?? change.operation.labelValues["name"] ?? "",
        ])
    }

    public var canSave: Bool { product != nil && amount != nil && !isSaving && session.permission(.write) == .allowed }

    private var amount: Double? {
        let text = counted.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let value = Double(text), value.isFinite, value >= 0 else { return nil }
        return value
    }

    public func load() async {
        failure = nil
        do {
            guard let id = change.operation.input["productId"]?.stringValue else { return failure = .notLoaded }
            product = try await session.client.call(Procedures.Product.getById, ByID(id: id))
        } catch {
            session.report(error)
            if product == nil { failure = .notLoaded }
        }
    }

    /// - Parameter reason: `offline.reconcileReason`, in the person's language:
    ///   it is kept in the product's history.
    public func save(reason: String) async {
        guard canSave, let amount, let product, let stock = product.totalStock else { return }
        isSaving = true
        defer { isSaving = false }
        failure = nil
        // Three decimals, as the server keeps them.
        let difference = ((amount - stock) * 1000).rounded() / 1000
        // The server refuses an adjustment of nothing, and there is nothing to adjust.
        guard difference != 0 else { return finish() }
        do {
            _ = try await session.client.call(Procedures.Inventory.adjustStock, AdjustStockInput(
                productId: product.id, quantity: difference, unit: product.defaultUnit, reason: reason,
                expectedStock: stock))
            finish()
        } catch {
            if case .applied = session.outcome(of: error) { return finish() }
            // Refused because the count moved meanwhile, or nobody knows: the
            // next attempt starts from what the server holds by then, so one
            // that did land is not added twice.
            await load()
            failure = .notSaved
        }
    }

    private func finish() {
        session.queue.discard(change.id)
        session.reads.serverChanged()
        isDone = true
    }
}
