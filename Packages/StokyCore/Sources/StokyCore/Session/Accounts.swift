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
        /// Asked to send first, and something was not sent or was refused.
        /// Nothing was removed and nobody was signed out.
        case unsent
    }

    public private(set) var state = State.loading
    public private(set) var sessions: [AccountSession] = []
    private var activeID: String?

    /// Nil when nobody is signed in.
    public var active: AccountSession? { sessions.first { $0.id == activeID } }

    @ObservationIgnored private let secrets: any SecretStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let userAgent: String
    @ObservationIgnored private let root: URL
    @ObservationIgnored private let timing: Timing
    @ObservationIgnored private let makeTransport: () -> any HTTPTransport
    @ObservationIgnored private lazy var signInTransport = makeTransport()

    private static let activeKey = "active"
    private static let installedKey = "installed"

    /// - Parameters:
    ///   - root: where each account keeps what it has not sent.
    ///   - transport: called once for each account, and once for everything that
    ///     happens before there is one.
    public init(secrets: any SecretStore, defaults: UserDefaults, userAgent: String,
                root: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0],
                timing: Timing = Timing(),
                transport: @escaping () -> any HTTPTransport = { URLSession.stoky() }) {
        self.secrets = secrets
        self.defaults = defaults
        self.userAgent = userAgent
        self.root = root
        self.timing = timing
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
        // Whoever these belong to may never sign in here again.
        for ended in sessions where ended.needsSignIn { Task { await ended.forgetReads() } }
    }

    /// The form is on screen for an account whose session has ended. What it
    /// kept to show without a signal goes now, as on the web's `/login`
    /// (`ShellCacheGuard.tsx`), and like there only if the server answers:
    /// with no way to sign in, those reads are all the person has.
    public func reachedSignIn(_ session: AccountSession) async {
        guard case .stoky = await ServerProbe.probe(session.client.server, over: signInTransport),
              session.needsSignIn else { return }
        await session.forgetReads()
    }

    // MARK: Coming back, for every account

    /// On launch and on every return to the app: sends what is queued, and what
    /// is on screen is asked for again if it is old.
    public func resume() {
        for session in sessions {
            session.outbox.start()
            session.reads.recheck()
        }
    }

    /// Each time the network comes, goes or changes.
    public func network(isOnline: Bool) {
        for session in sessions {
            session.outbox.network(isOnline: isOnline)
            if isOnline { session.reads.recheck() }
        }
    }

    /// When the app is left, for as long as iOS allows: waits out the undos
    /// that are still open, and sends.
    public func finishSending() async {
        let sending = sessions.map { session in Task { await session.outbox.finish() } }
        for each in sending { await each.value }
    }

    // MARK: Leaving

    /// "Enviar y cerrar sesión". It goes on only when everything was sent: a
    /// change refused on the way is one the person has not been told of.
    public func sendAndSignOut(_ session: AccountSession) async throws {
        let refused = session.queue.state.failed.count
        await session.outbox.send()
        let left = session.queue.state
        guard left.pending.isEmpty, left.failed.count <= refused else { throw SignOutError.unsent }
        try await signOut(session)
    }

    /// Ends the session on the server, then removes all this device holds for
    /// the account, unsent changes included, but its choice of starting screen. When the server cannot
    /// be told it throws `serverNotTold` and removes nothing: the person
    /// decides, with `tellingServer: false`.
    public func signOut(_ session: AccountSession, tellingServer: Bool = true) async throws {
        // One that has already ended has nothing to be told.
        if tellingServer, !session.needsSignIn {
            let ended = try? await BearerSignIn.signOut(session.client.server, token: session.account.token,
                                                        over: session.transport)
            guard ended == true else { throw SignOutError.serverNotTold }
            session.ended()
        }
        // First, or an answer on its way would write the directory again.
        await session.reads.purge()
        try session.queue.purgeAll()
        try secrets.remove(session.id)
        sessions.removeAll { $0.id == session.id }
        if active != nil { return }
        if let next = sessions.first { open(next) } else { try? secrets.remove(Self.activeKey) }
    }

    private func session(_ account: Account) -> AccountSession {
        AccountSession(account, userAgent: userAgent, transport: makeTransport(), defaults: defaults, root: root,
                       timing: timing) { [weak self] account in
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
