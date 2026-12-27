import Foundation
import StokyAPI

/// What the queue does with the answer to one change:
/// `stoky/src/lib/offline/classify.ts`, whose `transient` is two cases here
/// because only one of them is a strike.
public enum MutationOutcome: Sendable {
    /// The server has it.
    case applied
    /// Nobody knows whether it was applied: nothing answered, or something
    /// that is not Stoky did. Keep it and wait; not a strike.
    case noAnswer
    /// Stoky said "later". Keep it and wait; a strike.
    case transient
    /// The session ended. Stop, keep everything, ask for a sign-in.
    case auth
    /// Stoky said no and will keep saying no.
    case permanent
    /// The stock floor was hit. They did take the milk, so it is a question
    /// for a person and not a failure.
    case reconcile
    /// A barcode only a person can name.
    case review
}

public enum Classify {
    /// Strikes before a change is called exhausted.
    public static let maxAttempts = 8

    public static func outcome(of error: any Error, path: String) -> MutationOutcome {
        switch error {
        case TRPCClientError.server(let verdict): outcome(of: verdict.httpStatus, path: path)
        case TRPCClientError.decoding: .applied
        default: .noAnswer
        }
    }

    private static func outcome(of status: Int, path: String) -> MutationOutcome {
        switch (status, path) {
        case (401, _): .auth
        // 429 is the account's hourly lookup budget: as `transient` one scan
        // would hold every change behind it and then be given up.
        case (404, "product.resolveScan"), (429, "product.resolveScan"): .review
        case (409, "inventory.consumeStock"): .reconcile
        case (408, _), (425, _), (429, _), (500..., _): .transient
        default: .permanent
        }
    }
}
