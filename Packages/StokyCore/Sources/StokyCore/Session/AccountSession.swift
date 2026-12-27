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

    /// What this account has not sent yet. Screens read it; they write with
    /// `write`.
    public let queue: WriteQueue
    public let notices: Notices
    /// What its screens last saw, for their `Loader`s. Set by `init`, which has
    /// to be over before a closure can hold `self`.
    public private(set) var reads: ReadCache!

    private(set) var account: Account { didSet { notices.duration = snackbarDuration } }
    /// The server has ended the session. Nothing on the device is discarded:
    /// the person signs in again and goes on.
    public private(set) var needsSignIn = false
    /// The screen this person chose to start on, on this device.
    public var landingChoice: LandingScreen? {
        didSet { defaults.set(landingChoice?.rawValue, forKey: Self.landingKey(id)) }
    }

    @ObservationIgnored let outbox: Outbox
    @ObservationIgnored let transport: any HTTPTransport
    @ObservationIgnored private let token: SessionToken
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let root: URL
    @ObservationIgnored private let timing: Timing
    @ObservationIgnored private let save: (Account) throws -> Void

    init(_ account: Account, userAgent: String, transport: any HTTPTransport, defaults: UserDefaults, root: URL,
         timing: Timing, save: @escaping (Account) throws -> Void) {
        id = account.id
        self.account = account
        self.transport = transport
        self.defaults = defaults
        self.root = root
        self.timing = timing
        self.save = save
        token = SessionToken(account.token)
        client = TRPCClient(server: ServerConfiguration(baseURL: account.server, userAgent: userAgent),
                            transport: transport, authorizer: token)
        landingChoice = defaults.string(forKey: Self.landingKey(id)).flatMap(LandingScreen.init(rawValue:))
        queue = WriteQueue(client: client, userId: account.user.id, householdId: account.me?.household?.id ?? "",
                           root: root, now: timing.now)
        outbox = Outbox(queue, timing: timing)
        notices = Notices(timing: timing)
        notices.duration = snackbarDuration
        reads = openReads()
        outbox.onReport = { [weak self] report in
            if report.needsSignIn { self?.needsSignIn = true }
            if report.sent > 0 { self?.reads.serverChanged() }
        }
    }

    private func openReads() -> ReadCache {
        ReadCache(client: client, userId: account.user.id, root: root, report: { [weak self] in self?.report($0) },
                  now: { [timing] in timing.now() }, pause: { [timing] in try? await timing.sleep($0) })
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

    private var snackbarDuration: SnackbarDuration { me?.snackbarDuration ?? .default }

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
        if let household = me?.household?.id {
            queue.setHousehold(household)
            // What was waiting only to know the household.
            outbox.added()
        }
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
        queue.signedIn()
        outbox.start()
        reads.recheck()
    }

    /// The server was told that this session is over, so it is not told twice.
    func ended() { needsSignIn = true }

    /// Removes what its screens saw from the device and from memory; what an
    /// open screen shows stays there. The queue is kept: its unsent changes are
    /// what the person signs in to send. A purged cache keeps nothing more, so
    /// another takes its place.
    func forgetReads() async {
        await reads.purge()
        reads = openReads()
    }
}

// MARK: Writing without waiting for the server

extension AccountSession {
    /// Whether to offer a queued write: not to a role known to be refused.
    public func mayWrite<Input, Output>(_ procedure: Procedure<Replayed<Input>, Output>) -> Bool {
        Tier(queued: procedure.path).permission(for: me?.role) != .refused
    }

    /// Queues a change, shows it with an undo, and sends it once the undo has
    /// gone. The label is a sentence of the web's (`offline.usedUp`) and its
    /// values, amounts and units as they are stored.
    /// - Parameter undo: false sends it at once and shows nothing.
    /// - Returns: nil when there is no room for it, which the banner says.
    @discardableResult
    public func write<Input, Output>(
        _ procedure: Procedure<Replayed<Input>, Output>, _ input: Input,
        _ label: String, _ values: [String: JSONValue] = [:], undo: Bool = true
    ) -> UUID? {
        guard mayWrite(procedure),
              let id = try? queue.enqueue(procedure, input, labelKey: label, labelValues: values,
                                          hold: undo ? snackbarDuration.undoHold : 0) else { return nil }
        if undo {
            notices.held(.web(label, values), id, for: queue.holdRemaining(id)) { [weak self] in
                self?.cancel(id) ?? false
            }
        }
        outbox.added()
        return id
    }

    /// Takes back a change that has not been sent, as removing a row that was
    /// just added does. False when it is on its way.
    @discardableResult
    public func cancel(_ id: UUID) -> Bool {
        guard queue.cancel(id) else { return false }
        notices.withdraw(id)
        // It may have been what the ones behind were waiting for.
        outbox.start()
        return true
    }

    /// "Enviar ahora".
    public func sendNow() { outbox.start() }

    public func retry(_ change: FailedOperation) {
        queue.retry(change.id)
        outbox.start()
    }

    /// - Parameter named: the change's label in words, for the sentence that
    ///   offers it back.
    public func discard(_ change: FailedOperation, named label: String) {
        guard let gone = queue.discard(change.id) else { return }
        notices.done(.web("offline.discarded", ["label": .string(label)]), for: snackbarDuration.undoHold) { [queue] in
            queue.restore(gone)
        }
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
