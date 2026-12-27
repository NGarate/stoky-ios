import Foundation
import Observation
import StokyAPI

/// Getting in, step by step: which server, who, and for an account with two-step
/// verification a code. One per form, gone with it.
@MainActor
@Observable
public final class SignInFlow {
    public enum Field: Hashable, Sendable {
        case address, email, password, code, backupCode
    }

    /// Why the last attempt went no further. Each has its own sentence.
    public enum Refusal: Hashable, Sendable {
        /// Left empty; for the address, also not an address, and for the code,
        /// not six digits.
        case missing(Set<Field>)
        case notStoky(status: Int)
        case untrusted
        /// `isLocal`: the phone may be the one refusing, for want of permission
        /// to use the local network. iOS does not say which.
        case unreachable(reason: String, isLocal: Bool)
        case wrongCredentials
        /// By a server that takes the code only from the web.
        case twoStepRequired
        case wrongCode(BearerSignIn.CodeKind)
        /// Said over the password, which is what is asked again.
        case codeExpired
        case codeLocked
        case codesSpent
        case codeUnreadable
        case rateLimited(account: Bool, minutes: Int?)
        case unavailable
        case failed
    }

    public var address = ""
    public var email: String
    public var password = ""

    public var code = ""

    /// The server that answered. While nil, the address is what is being asked.
    public private(set) var server: ServerConfiguration?
    /// While not nil, a code of this kind is what is being asked.
    public private(set) var codeKind: BearerSignIn.CodeKind?
    /// The server answers and says it is not well, so signing in may fail.
    public private(set) var isDegraded = false
    public private(set) var isWorking = false
    public private(set) var isSignedIn = false
    public private(set) var refusal: Refusal?
    /// Grows with every refusal, an identical one included.
    public private(set) var refusals = 0

    /// What the password earned and the code completes. A credential for ten
    /// minutes: here only, and dropped with the step.
    @ObservationIgnored private(set) var challenge: String?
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
        askForPassword()
    }

    public func signIn() async {
        guard !isWorking, codeKind == nil, let server else { return }
        let email = email.trimmingCharacters(in: .whitespacesAndNewlines)
        var missing: Set<Field> = []
        if email.isEmpty { missing.insert(.email) }
        if password.isEmpty { missing.insert(.password) }
        guard missing.isEmpty else { return refuse(.missing(missing)) }

        begin()
        let outcome = try? await BearerSignIn.signIn(server, email: email, password: password, over: transport)
        isWorking = false
        switch outcome {
        case .signedIn(let token, let user): open(server, user, token)
        case .wrongCredentials: refuse(.wrongCredentials)
        case .twoStepRequired(let challenge?):
            self.challenge = challenge
            password = ""
            codeKind = .totp
        case .twoStepRequired(nil): refuse(.twoStepRequired)
        case .rateLimited(let account, let seconds): refuse(.rateLimited(account: account, minutes: minutes(seconds)))
        // An origin the server does not trust is its configuration, not the
        // person's input (`CODES` in `stoky/src/lib/auth/client.ts`).
        case .unavailable, .forbidden: refuse(.unavailable)
        case .unexpected, nil: refuse(.failed)
        }
    }

    // MARK: The code

    /// From the authenticator's code to a backup one, or back.
    public func useCode(_ kind: BearerSignIn.CodeKind) {
        guard !isWorking, codeKind != nil else { return }
        code = ""
        refusal = nil
        codeKind = kind
    }

    /// The challenge is left to expire: the next password earns another.
    public func backToPassword() {
        guard !isWorking else { return }
        askForPassword()
    }

    public func verifyCode() async {
        guard !isWorking, let server, let codeKind, let challenge else { return }
        // Pasted as "123 456". Five wrong ones end the challenge and most of the
        // address's budget, so what cannot be a code is not sent.
        let code = code.filter { !$0.isWhitespace }
        switch codeKind {
        case .totp where code.count != 6 || !code.allSatisfy { ("0"..."9").contains($0) }:
            return refuse(.missing([.code]))
        case .backup where code.isEmpty:
            return refuse(.missing([.backupCode]))
        default: break
        }

        begin()
        let outcome = try? await BearerSignIn.verify(code, codeKind, challenge: challenge, on: server, over: transport)
        isWorking = false
        switch outcome {
        case .signedIn(let token, let user):
            self.challenge = nil
            open(server, user, token)
            // The challenge is spent, so a token that could not be kept starts over.
            if !isSignedIn { self.codeKind = nil }
            self.code = ""
        case .wrongCode:
            // The next one is another; a backup code may be one letter away.
            if codeKind == .totp { self.code = "" }
            refuse(.wrongCode(codeKind))
        case .startAgain:
            askForPassword()
            refuse(.codeExpired)
        case .rateLimited(let seconds): refuse(.rateLimited(account: false, minutes: minutes(seconds)))
        case .accountLocked: refuse(.codeLocked)
        case .codesSpent: refuse(.codesSpent)
        case .unreadable: refuse(.codeUnreadable)
        case .unavailable: refuse(.unavailable)
        case .unexpected, nil: refuse(.failed)
        }
    }

    private func askForPassword() {
        challenge = nil
        codeKind = nil
        code = ""
        refusal = nil
    }

    private func open(_ server: ServerConfiguration, _ user: BearerSignIn.User, _ token: String) {
        do {
            try onSignedIn(Account(server: server.baseURL, user: user, token: token))
            password = ""
            isSignedIn = true
        } catch {
            refuse(.failed)
        }
    }

    private func minutes(_ seconds: Int?) -> Int? { seconds.map { max(1, ($0 + 59) / 60) } }

    private func begin() {
        refusal = nil
        isWorking = true
    }

    private func refuse(_ reason: Refusal) {
        refusal = reason
        refusals += 1
    }
}
