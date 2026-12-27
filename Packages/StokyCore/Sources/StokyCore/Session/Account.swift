import Foundation
import StokyAPI

/// One person on one server, and the token that proves it: what the Keychain
/// holds, one item each.
struct Account: Codable, Hashable, Sendable {
    /// The server's origin.
    let server: URL
    let user: BearerSignIn.User
    var token: String
    /// `auth.me` as it was last answered; nil until it has been.
    var me: Me?

    /// Everything the device keeps for an account is kept under this.
    var id: String { "\(server.absoluteString) \(user.id)" }

    init(server: URL, user: BearerSignIn.User, token: String, me: Me? = nil) {
        self.server = server
        self.user = user
        self.token = token
        self.me = me
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        server = try container.decode(URL.self, forKey: .server)
        user = try container.decode(BearerSignIn.User.self, forKey: .user)
        token = try container.decode(String.self, forKey: .token)
        // Another version of the app may have written it. It is asked for again
        // anyway, and must not cost the person their session.
        me = try? container.decode(Me.self, forKey: .me)
    }
}

/// Where secrets are kept: the Keychain in the app, a dictionary in tests.
/// Every call throws while the device has not been unlocked since it started.
@MainActor
public protocol SecretStore {
    func keys() throws -> [String]
    func get(_ key: String) throws -> Data?
    func set(_ data: Data, for key: String) throws
    func remove(_ key: String) throws
}
