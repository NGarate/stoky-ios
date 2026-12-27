import Foundation
import Observation
import StokyAPI

/// A signed-in account: who it is, what its role allows, and the client that
/// speaks to its server. It lasts as long as the account is on the device, so
/// signing in again disturbs neither the open screens nor what is waiting to
/// be sent.
@MainActor
@Observable
public final class AccountSession: Identifiable {
    public nonisolated let id: String
    public nonisolated let client: TRPCClient

    private(set) var account: Account
    /// The server has ended the session. Nothing on the device is discarded:
    /// the person signs in again and goes on.
    public private(set) var needsSignIn = false
    /// The screen this person chose to start on, on this device.
    public var landingChoice: LandingScreen? {
        didSet { defaults.set(landingChoice?.rawValue, forKey: Self.landingKey(id)) }
    }

    @ObservationIgnored let transport: any HTTPTransport
    @ObservationIgnored private let token: SessionToken
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let save: (Account) throws -> Void

    init(_ account: Account, userAgent: String, transport: any HTTPTransport, defaults: UserDefaults,
         save: @escaping (Account) throws -> Void) {
        id = account.id
        self.account = account
        self.transport = transport
        self.defaults = defaults
        self.save = save
        token = SessionToken(account.token)
        client = TRPCClient(server: ServerConfiguration(baseURL: account.server, userAgent: userAgent),
                            transport: transport, authorizer: token)
        landingChoice = defaults.string(forKey: Self.landingKey(id)).flatMap(LandingScreen.init(rawValue:))
    }

    private static func landingKey(_ id: String) -> String { "landing \(id)" }

    /// `composedByUserId` on every queued change.
    public var userId: String { account.user.id }
    public var name: String { account.me?.name ?? account.user.name }
    /// What a person calls it: the host, and the port when there is one.
    public var serverName: String { account.server.serverName }
    public var email: String { account.me?.email ?? account.user.email }
    /// Household, role, how long notices last. Nil until `auth.me` has been
    /// answered once for this account; afterwards the last answer, offline too.
    public var me: Me? { account.me }

    public var landing: Landing { Landing(choice: landingChoice, role: me?.role) }

    public func permission(_ tier: Tier) -> Permission { tier.permission(for: me?.role) }

    /// Asks the server for `me` again. After changing something it holds, too:
    /// the household's name, how long notices last.
    public func refresh() async throws {
        do {
            account.me = try await client.call(Procedures.Auth.me)
        } catch {
            report(error)
            throw error
        }
        // Not kept is not lost: the next launch asks again.
        try? save(account)
    }

    /// Every error a call of this account's throws comes through here: a 401
    /// means the session has ended, whoever asked. The rest is the caller's.
    public func report(_ error: any Error) {
        if case TRPCClientError.server(let verdict) = error, verdict.httpStatus == 401 { needsSignIn = true }
    }

    func signedInAgain(_ account: Account) {
        self.account = account
        token.value = account.token
        needsSignIn = false
    }
}

/// The token on every request. A box, because the client that carries it is
/// already in the hands of open screens when a new one arrives.
@MainActor
private final class SessionToken: RequestAuthorizer {
    var value: String

    init(_ value: String) { self.value = value }

    func authorizationHeaders() async -> [String: String] {
        await BearerAuthorizer(token: value).authorizationHeaders()
    }
}
