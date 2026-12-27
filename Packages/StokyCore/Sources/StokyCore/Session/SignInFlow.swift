import Foundation
import Observation
import StokyAPI

/// Getting in, step by step: which server, then who. One per form, gone with it.
@MainActor
@Observable
public final class SignInFlow {
    public enum Field: Hashable, Sendable {
        case address, email, password
    }

    /// Why the last attempt went no further. Each has its own sentence.
    public enum Refusal: Hashable, Sendable {
        /// Left empty; for the address, also not an address.
        case missing(Set<Field>)
        case notStoky(status: Int)
        case untrusted
        /// `isLocal`: the phone may be the one refusing, for want of permission
        /// to use the local network. iOS does not say which.
        case unreachable(reason: String, isLocal: Bool)
        case wrongCredentials
        case twoStepRequired
        case rateLimited(account: Bool, minutes: Int?)
        case unavailable
        case failed
    }

    public var address = ""
    public var email: String
    public var password = ""

    /// The server that answered. While nil, the address is what is being asked.
    public private(set) var server: ServerConfiguration?
    /// The server answers and says it is not well, so signing in may fail.
    public private(set) var isDegraded = false
    public private(set) var isWorking = false
    public private(set) var isSignedIn = false
    public private(set) var refusal: Refusal?
    /// Grows with every refusal, an identical one included.
    public private(set) var refusals = 0

    @ObservationIgnored private let userAgent: String
    @ObservationIgnored private let transport: any HTTPTransport
    @ObservationIgnored private let onSignedIn: (Account) throws -> Void

    init(server: ServerConfiguration?, email: String, userAgent: String, transport: any HTTPTransport,
         onSignedIn: @escaping (Account) throws -> Void) {
        self.server = server
        self.email = email
        self.userAgent = userAgent
        self.transport = transport
        self.onSignedIn = onSignedIn
    }

    public func isMissing(_ field: Field) -> Bool {
        if case .missing(let fields) = refusal { return fields.contains(field) }
        return false
    }

    public func checkAddress() async {
        guard !isWorking else { return }
        guard let origin = ServerProbe.normalize(address)?.origin else { return refuse(.missing([.address])) }
        let candidate = ServerConfiguration(baseURL: origin, userAgent: userAgent)
        begin()
        let outcome = await ServerProbe.probe(candidate, over: transport)
        isWorking = false
        switch outcome {
        case .stoky(let isHealthy):
            server = candidate
            isDegraded = !isHealthy
        case .notStoky(let status): refuse(.notStoky(status: status))
        case .untrusted: refuse(.untrusted)
        // `normalize` leaves plain HTTP only on a local address.
        case .unreachable(let reason): refuse(.unreachable(reason: reason, isLocal: origin.scheme == "http"))
        }
    }

    public func changeServer() {
        guard !isWorking else { return }
        server = nil
        password = ""
        refusal = nil
    }

    public func signIn() async {
        guard !isWorking, let server else { return }
        let email = email.trimmingCharacters(in: .whitespacesAndNewlines)
        var missing: Set<Field> = []
        if email.isEmpty { missing.insert(.email) }
        if password.isEmpty { missing.insert(.password) }
        guard missing.isEmpty else { return refuse(.missing(missing)) }

        begin()
        let outcome = try? await BearerSignIn.signIn(server, email: email, password: password, over: transport)
        isWorking = false
        switch outcome {
        case .signedIn(let token, let user):
            do {
                try onSignedIn(Account(server: server.baseURL, user: user, token: token))
                password = ""
                isSignedIn = true
            } catch {
                refuse(.failed)
            }
        case .wrongCredentials: refuse(.wrongCredentials)
        case .twoStepRequired: refuse(.twoStepRequired)
        case .rateLimited(let account, let seconds):
            refuse(.rateLimited(account: account, minutes: seconds.map { max(1, ($0 + 59) / 60) }))
        // An origin the server does not trust is its configuration, not the
        // person's input (`CODES` in `stoky/src/lib/auth/client.ts`).
        case .unavailable, .forbidden: refuse(.unavailable)
        case .unexpected, nil: refuse(.failed)
        }
    }

    private func begin() {
        refusal = nil
        isWorking = true
    }

    private func refuse(_ reason: Refusal) {
        refusal = reason
        refusals += 1
    }
}
