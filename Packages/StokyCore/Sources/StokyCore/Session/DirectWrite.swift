import Foundation
import StokyAPI
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// What became of a write sent directly, not through the queue, that threw.
/// None of these is a reason to send it again without asking.
public enum WriteOutcome: Sendable {
    /// Saved: only its answer could not be read.
    case applied
    /// Stoky said no. The screen words it by `code`, or by `message` where the
    /// web does; that text itself is English and never shown.
    case refused(TRPCError)
    /// It never left the device.
    case notSent
    /// Nobody knows. Ask the server what it has before anything else.
    case unknown

    init(_ error: any Error) {
        self = switch error {
        case TRPCClientError.decoding: .applied
        case TRPCClientError.server(let verdict): .refused(verdict)
        case let error as URLError where Self.beforeSending.contains(error.code): .notSent
        default: .unknown
        }
    }

    /// The connection was never made.
    private static let beforeSending: Set<URLError.Code> = [
        .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .callIsActive,
        .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost,
        .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
        .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid,
    ]
}

extension Phrase {
    public static let writeNotSent = Phrase.app("write.notSent")
    public static let writeUnknown = Phrase.app("write.unknown")
}

extension AccountSession {
    /// For the `catch` of a direct write, in place of `report`.
    public func outcome(of error: any Error) -> WriteOutcome {
        report(error)
        return WriteOutcome(error)
    }
}
