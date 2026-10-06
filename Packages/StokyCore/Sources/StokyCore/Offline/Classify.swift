import Foundation
import StokyAPI

/// `stoky/src/lib/offline/classify.ts`.
///
/// What the queue does with a mutation that failed depends on the HTTP
/// status the server attached, and on which procedure it was: a 409 on
/// `consumeStock` means the stock moved under us and a person has to
/// reconcile, a 404 on `resolveScan` means a barcode nobody knows and a
/// person has to fill in a product. Same table, same eight-strike limit.
public enum MutationOutcome: String, Sendable, Equatable {
    /// No answer, or an answer that says try later. Not a strike unless the
    /// server actually responded.
    case transient
    /// 401: stop draining, keep everything, ask for a sign-in.
    case auth
    /// The server said no and will keep saying no.
    case permanent
    /// 409 on a consume: the stock floor was hit.
    case reconcile
    /// 404 on a scan: the barcode is unknown everywhere.
    case review
}

public enum Classify {
    static let reconcilable: Set<String> = ["inventory.consumeStock"]
    static let reviewable: Set<String> = ["product.resolveScan"]
    static let retryableStatuses: Set<Int> = [408, 425, 429]

    /// Responses that reached the server, before the op is given up.
    public static let maxAttempts = 8

    public static func httpStatus(of error: Error) -> Int? {
        switch error {
        case let TRPCClientError.server(trpc): return trpc.httpStatus
        case let TRPCClientError.unreadableResponse(status, _): return status
        default: return nil
        }
    }

    public static func outcome(of error: Error, path: String) -> MutationOutcome {
        guard let status = httpStatus(of: error) else { return .transient }
        if status == 401 { return .auth }
        if status >= 500 { return .transient }
        if retryableStatuses.contains(status) { return .transient }
        if status == 409, reconcilable.contains(path) { return .reconcile }
        if status == 404, reviewable.contains(path) { return .review }
        return .permanent
    }
}
