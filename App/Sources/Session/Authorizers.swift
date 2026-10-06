import Foundation
import StokyAPI

/// Bearer device token (PLAN Phase 0). The token never leaves the Keychain
/// except as this header.
struct BearerAuthorizer: RequestAuthorizer {
    let token: String

    func authorizationHeaders() async -> [String: String] {
        ["Authorization": "Bearer \(token)"]
    }
}

/// The web's session cookie, for servers without device tokens.
///
/// The cookie rides in the `URLSession`'s own jar, so there is no header to
/// add here; this type exists so the client is built the same way for both
/// methods and so `AccountSession` knows to re-sign-in on 401 instead of
/// prompting. The jar is an ephemeral one per account, and the session cookie
/// is copied to the Keychain after each sign-in so a relaunch restores it.
struct CookieAuthorizer: RequestAuthorizer {
    func authorizationHeaders() async -> [String: String] { [:] }
}
