import Foundation
import StokyAPI

/// One server and one user on it. A household member has one; the owner, who
/// runs a development server beside the real one, has two. Every account owns
/// its own database file and its own Keychain item, so switching never mixes
/// one household's cache or queue with another's.
struct Account: Codable, Hashable, Identifiable, Sendable {
    enum AuthMethod: String, Codable, Sendable {
        /// `Authorization: Bearer stk_…`, minted by `auth.createDeviceToken`
        /// on a server with the `deviceTokens` capability (PLAN Phase 0).
        case deviceToken
        /// The web's own session cookie, for a server that has not been
        /// upgraded; re-signed-in silently from the Keychain on 401.
        case sessionCookie
    }

    var id: UUID
    var serverURL: URL
    var email: String
    /// The server-side user cuid: `composedByUserId` on every replayable op.
    var userId: String
    var householdId: String?
    var role: HouseholdRole
    var authMethod: AuthMethod
    var displayName: String?
    var serverVersion: String?

    var server: ServerConfiguration {
        ServerConfiguration(baseURL: serverURL, userAgent: "Stoky-iOS/\(Bundle.main.shortVersion)")
    }

    /// Where the Keychain keeps this account's secret (token or cookie).
    var keychainKey: String { "account.\(id.uuidString)" }
}

extension Bundle {
    var shortVersion: String {
        (infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0"
    }
}
