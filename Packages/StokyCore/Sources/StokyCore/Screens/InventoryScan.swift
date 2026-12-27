import Foundation
import Observation
import StokyAPI

/// What follows from looking a code up:
/// `src/app/(dashboard)/products/scan/page.tsx`.
public enum InventoryScanStep: Equatable, Sendable {
    case product(id: String, notice: Phrase)
    /// The form for a new product, which is itself the answer; with a notice
    /// when it is empty for another reason than nobody knowing the code.
    case create(notice: Phrase?)
    /// Keep the code and look it up when there is a connection.
    case queue
    /// Say so, and leave the code in the field so that one tap sends it again.
    case typeAgain

    public init(_ result: ScanResult) {
        guard let product = result.product else {
            self = .create(notice: nil)
            return
        }
        self = .product(id: product.id, notice: .web(
            result.source == .local ? "products.scan.foundExisting" : "products.scan.createdFromLookup",
            ["name": .string(product.name)]))
    }

    public init(_ outcome: WriteOutcome, barcode: String) {
        self = switch outcome {
        case .notSent, .unknown: .queue
        // The hour's budget of new codes is spent: asking again would be refused again.
        case .refused(let no) where no.httpStatus == 429:
            .create(notice: .web("products.scan.lookupThrottled", ["barcode": .string(barcode)]))
        // An answer that cannot be read is not a missing connection.
        case .refused, .applied: .typeAgain
        }
    }
}

/// The scan screen while it is open: one code looked up at a time.
@MainActor
@Observable
public final class InventoryScan {
    public enum Destination: Equatable, Sendable {
        case product(id: String)
        case newProduct(barcode: String)
    }

    /// The field under the camera.
    public var typed = ""
    /// Why the code in the field was not found.
    public private(set) var problem: Phrase?
    /// The code being looked up.
    public private(set) var looking: String?

    public init() {}

    /// - Returns: where to go. Nil to go on scanning.
    public func look(up barcode: String, in session: AccountSession) async -> Destination? {
        guard looking == nil else { return nil }
        problem = nil
        looking = barcode
        defer { looking = nil }

        let step: InventoryScanStep
        do {
            let result = try await session.client.call(Procedures.Product.scanBarcode, BarcodeInput(barcode: barcode))
            // Found elsewhere, it has just been created here.
            if result.product != nil, result.source != .local { session.reads.serverChanged() }
            step = InventoryScanStep(result)
        } catch {
            let outcome = session.outcome(of: error)
            if case .applied = outcome { session.reads.serverChanged() }
            step = InventoryScanStep(outcome, barcode: barcode)
        }

        switch step {
        case .product(let id, let notice):
            session.notices.done(notice)
            return .product(id: id)
        case .create(let notice):
            if let notice { session.notices.done(notice) }
            return .newProduct(barcode: barcode)
        case .queue where session.queueScan(barcode):
            typed = ""
            return nil
        // A queue with no room, or a role it does not take scans from.
        case .queue, .typeAgain:
            typed = barcode
            problem = .web("products.scan.lookupFailed", ["barcode": .string(barcode)])
            return nil
        }
    }
}

extension AccountSession {
    /// The same code twice without a signal is a double tap, not two scans.
    /// - Returns: false when it could not be kept.
    func queueScan(_ barcode: String) -> Bool {
        let code: [String: JSONValue] = ["barcode": .string(barcode)]
        let waits = queue.state.pending.contains {
            $0.path == Procedures.Product.resolveScan.path && $0.input["barcode"]?.stringValue == barcode
        }
        if !waits {
            guard write(Procedures.Product.resolveScan, BarcodeInput(barcode: barcode),
                        "offline.scannedBarcode", code, undo: false) != nil else { return false }
        }
        notices.done(.web(waits ? "products.scan.alreadyQueued" : "products.scan.queuedOffline", code))
        return true
    }
}
