import Foundation
import Observation
import StokyAPI
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The accounts on this device and which one is open.
@MainActor
@Observable
public final class Accounts {
    public enum State: Sendable {
        case loading
        /// The secrets cannot be read, as before the first unlock. It is not
        /// "no accounts": `load` again later.
        case unreadable
        case ready
    }

    public enum SignOutError: Error {
        /// Nothing was removed. The session is still open on the server.
        case serverNotTold
    }

    public private(set) var state = State.loading
    public private(set) var sessions: [AccountSession] = []
    private var activeID: String?

    /// Nil when nobody is signed in.
    public var active: AccountSession? { sessions.first { $0.id == activeID } }

    @ObservationIgnored private let secrets: any SecretStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let userAgent: String
    @ObservationIgnored private let makeTransport: () -> any HTTPTransport
    @ObservationIgnored private lazy var signInTransport = makeTransport()

    private static let activeKey = "active"
    private static let installedKey = "installed"

    /// - Parameter transport: called once for each account, and once for
    ///   everything that happens before there is one.
    public init(secrets: any SecretStore, defaults: UserDefaults, userAgent: String,
                transport: @escaping () -> any HTTPTransport = { URLSession.stoky() }) {
        self.secrets = secrets
        self.defaults = defaults
        self.userAgent = userAgent
        makeTransport = transport
    }

    /// Call it with the app on screen, not from its `init`: iOS may run that
    /// before the first unlock, when `defaults` reads as empty and this would
    /// take the app for newly installed.
    public func load() {
        guard state != .ready else { return }
        do {
            // Keychain items outlive the app; `defaults` does not.
            if !defaults.bool(forKey: Self.installedKey) {
                for key in try secrets.keys() { try secrets.remove(key) }
                defaults.set(true, forKey: Self.installedKey)
            }
            sessions = try secrets.keys().filter { $0 != Self.activeKey }.sorted()
                .compactMap { try secrets.get($0) }
                .compactMap { try? JSONDecoder().decode(Account.self, from: $0) }
                .map(session)
            activeID = try secrets.get(Self.activeKey).map { String(decoding: $0, as: UTF8.self) }
            if active == nil { activeID = sessions.first?.id }
            state = .ready
        } catch {
            state = .unreadable
        }
    }

    public func open(_ session: AccountSession) {
        activeID = session.id
        // Not kept only means another one opens at the next launch.
        try? secrets.set(Data(session.id.utf8), for: Self.activeKey)
    }

    /// The steps of signing in: for a new account, or again for one whose
    /// session has ended. When they succeed that account is the open one.
    public func signIn(again session: AccountSession? = nil) -> SignInFlow {
        SignInFlow(server: session?.client.server, email: session?.email ?? "", userAgent: userAgent,
                   transport: signInTransport, onSignedIn: signedIn)
    }

    /// The same person on the same server is the same account, whichever way
    /// they came to sign in.
    private func signedIn(_ account: Account) throws {
        var account = account
        let known = sessions.first { $0.id == account.id }
        account.me = known?.me
        try write(account)
        if let known {
            known.signedInAgain(account)
            open(known)
        } else {
            let new = session(account)
            sessions.append(new)
            open(new)
        }
    }

    /// Ends the session on the server, then removes all this device holds for
    /// the account but its choice of starting screen. When the server cannot
    /// be told it throws `serverNotTold` and removes nothing: the person
    /// decides, with `tellingServer: false`.
    public func signOut(_ session: AccountSession, tellingServer: Bool = true) async throws {
        // One that has already ended has nothing to be told.
        if tellingServer, !session.needsSignIn {
            let ended = try? await BearerSignIn.signOut(session.client.server, token: session.account.token,
                                                        over: session.transport)
            guard ended == true else { throw SignOutError.serverNotTold }
        }
        // The write queue's `purgeAll` goes here.
        try secrets.remove(session.id)
        sessions.removeAll { $0.id == session.id }
        if active != nil { return }
        if let next = sessions.first { open(next) } else { try? secrets.remove(Self.activeKey) }
    }

    private func session(_ account: Account) -> AccountSession {
        AccountSession(account, userAgent: userAgent, transport: makeTransport(), defaults: defaults) { [weak self] account in
            // An answer that was on its way while the person signed out must not
            // put the token back.
            guard let self, sessions.contains(where: { $0.id == account.id }) else { return }
            try write(account)
        }
    }

    private func write(_ account: Account) throws {
        try secrets.set(JSONEncoder().encode(account), for: account.id)
    }
}
