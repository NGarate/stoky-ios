import Foundation
import Observation
import StokyAPI

/// Which of the camera's reads count (`src/components/barcode/Scanner.tsx`). The
/// camera reports the code in front of it many times a second.
public struct ScanGate {
    /// Out of sight for this long, the same code is another packet.
    static let window: TimeInterval = 2

    private let continuous: Bool
    private var isClosed = false
    private var last: (code: String, seen: Date)?

    /// - Parameters:
    ///   - continuous: false for one read and no more.
    ///   - justRead: a code dealt with already, which may still be in view.
    public init(continuous: Bool, justRead: String? = nil, at now: Date) {
        self.continuous = continuous
        last = justRead.map { ($0, now) }
    }

    /// The code to act on, or nil: not a product's, the one just read, or not now.
    public mutating func accept(_ payload: String, at now: Date, isBusy: Bool = false) -> String? {
        guard !isClosed, let code = Self.typed(Self.asWeb(payload)) else { return nil }
        if let last, last.code == code, now.timeIntervalSince(last.seen) < Self.window {
            // Still in front of the camera, busy or not.
            self.last?.seen = now
            return nil
        }
        guard !isBusy else { return nil }
        last = (code, now)
        isClosed = !continuous
        return code
    }

    /// The camera starts again. What it read last may still be in view.
    public mutating func reopen(at now: Date) {
        isClosed = false
        last?.seen = now
    }

    /// A code written by hand, as the server takes it. Nil when it would refuse it.
    public static func typed(_ text: String) -> String? {
        BarcodeInput.isValid(text) ? text.trimmingCharacters(in: .whitespacesAndNewlines) : nil
    }

    /// Apple reads a UPC-A as an EAN-13 that starts with 0, and the web's reader as
    /// its 12 digits. A product scanned on one must be found on the other.
    private static func asWeb(_ payload: String) -> String {
        payload.count == 13 && payload.hasPrefix("0") ? String(payload.dropFirst()) : payload
    }
}

/// Why there is no picture. Each has a different next step.
public enum CameraProblem: Sendable {
    /// Refused by the person, or by Screen Time.
    case denied
    /// None, or one that cannot read codes: a simulator.
    case missing
    case busy

    /// Before opening it. Nil when it can be opened.
    public init?(isSupported: Bool, isAuthorized: Bool, isAvailable: Bool) {
        if !isSupported { self = .missing } else if !isAuthorized || !isAvailable { self = .denied } else { return nil }
    }

    public var words: Phrase {
        switch self {
        case .denied: .app("permission.camera")
        case .missing: .web("products.scan.cameraNotFound")
        case .busy: .web("products.scan.cameraBusy")
        }
    }
}

/// A scan that ends in a product (`src/components/barcode/ScanProductDialog.tsx`):
/// one of the household's, or for a code it does not know, one looked up in Open
/// Food Facts or created with the code on it. Each step returns the product once
/// there is one, and leaves `phase` for the screen when there is not.
@MainActor
@Observable
public final class ProductScan {
    public enum Phase: Equatable, Sendable {
        case scanning
        case looking(String)
        /// No product of the household's has it.
        case unknown(String)
        case failed(String)
    }

    public enum Work: Sendable { case lookup, creation }

    public private(set) var phase = Phase.scanning
    /// Open Food Facts does not know it either.
    public private(set) var lookupMissed = false
    public private(set) var problem: Phrase?
    /// The write on its way. One at a time.
    public private(set) var work: Work?

    @ObservationIgnored private let session: AccountSession

    public init(_ session: AccountSession) { self.session = session }

    public func look(_ code: String) async -> PickedProduct? {
        guard phase != .looking(code) else { return nil }
        phase = .looking(code)
        do {
            if let product = try await session.product(withCode: code) { return product }
            phase = .unknown(code)
        } catch {
            session.report(error)
            phase = .failed(code)
        }
        return nil
    }

    public func lookUpOutside() async -> PickedProduct? {
        guard case .unknown(let code) = phase, work == nil else { return nil }
        (work, problem) = (.lookup, nil)
        defer { work = nil }
        do {
            let result = try await session.client.call(Procedures.Product.scanBarcode, BarcodeInput(barcode: code))
            guard let product = result.product else {
                lookupMissed = true
                return nil
            }
            session.reads.serverChanged()
            return PickedProduct(product)
        } catch {
            switch session.outcome(of: error) {
            case .refused, .notSent: break
            case .applied, .unknown:
                session.reads.serverChanged()
                if let product = try? await session.product(withCode: code) { return product }
            }
            // Pressing again is safe: the server looks at home before outside.
            problem = .web("products.scanPick.lookupFailed")
            return nil
        }
    }

    public func create(named name: String) async -> PickedProduct? {
        guard case .unknown(let code) = phase, work == nil else { return nil }
        (work, problem) = (.creation, nil)
        defer { work = nil }
        switch await session.createProduct(CreateProductInput(name: name, barcode: code)) {
        case .created(let product): return product
        case .failed(let why):
            problem = why
            return nil
        }
    }

    /// Back to the camera.
    public func restart() {
        phase = .scanning
        lookupMissed = false
        problem = nil
    }
}
