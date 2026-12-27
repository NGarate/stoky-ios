import Foundation
import StokyAPI
import Testing
@testable import StokyCore

@MainActor
struct SessionSignInTests {
    let phone = SignInPhone()

    private func atPassword() async -> SignInFlow {
        let flow = phone.launch().signIn()
        flow.address = "stoky.example.org"
        await flow.checkAddress()
        flow.email = " noel@example.org "
        flow.password = "secret"
        return flow
    }

    // MARK: Which server

    @Test func theAddressLeadsToThePassword() async {
        let flow = await atPassword()
        #expect(flow.server?.baseURL.absoluteString == "https://stoky.example.org")
        #expect(!flow.isDegraded)
        #expect(flow.refusal == nil)
    }

    /// One origin, one account, however it was typed.
    @Test func theSchemesOwnPortIsNotPartOfTheAddress() async {
        let flow = phone.launch().signIn()
        flow.address = "https://Stoky.Example.org:443/login"
        await flow.checkAddress()
        #expect(flow.server?.baseURL.absoluteString == "https://stoky.example.org")
    }

    @Test func anUnwellServerSaysSoAndGoesOn() async {
        phone.server.health = .init(status: 503, body: #"{"status":"degraded"}"#)
        let flow = await atPassword()
        #expect(flow.server != nil)
        #expect(flow.isDegraded)
    }

    @Test(arguments: ["", "   ", "https://"])
    func notAnAddress(text: String) async {
        let flow = phone.launch().signIn()
        flow.address = text
        await flow.checkAddress()
        #expect(flow.isMissing(.address))
        #expect(phone.server.requests.isEmpty)
    }

    @Test func eachAnswerThatIsNotStokyHasItsReason() async {
        phone.server.health = .init(status: 301)
        #expect(await atPassword().refusal == .notStoky(status: 301))
        phone.server.health = .init(failure: .serverCertificateUntrusted)
        #expect(await atPassword().refusal == .untrusted)
        phone.server.health = .offline
        let flow = await atPassword()
        guard case .unreachable(_, isLocal: false) = flow.refusal else { return #expect(Bool(false)) }
        #expect(flow.server == nil)

        flow.address = "192.168.1.5:3000"
        await flow.checkAddress()
        guard case .unreachable(_, isLocal: true) = flow.refusal else { return #expect(Bool(false)) }
        #expect(flow.refusals == 2)
    }

    // MARK: Who

    @Test func signingInOpensTheAccount() async throws {
        let accounts = phone.launch()
        let flow = await phone.signIn(accounts)
        #expect(flow.refusal == nil)
        #expect(flow.isSignedIn)
        #expect(flow.password.isEmpty)
        #expect(accounts.active?.email == "noel@example.org")
        let body = try JSONValue.parse(try #require(phone.server.calls(to: "sign-in/email").first?.httpBody))
        #expect(body == ["email": "noel@example.org", "password": "secret", "rememberMe": true])
    }

    @Test func whatIsLeftEmptyIsSaidWithoutAsking() async {
        let flow = await atPassword()
        flow.email = "  "
        flow.password = ""
        await flow.signIn()
        #expect(flow.refusal == .missing([.email, .password]))
        #expect(flow.isMissing(.password))
        flow.email = "noel@example.org"
        await flow.signIn()
        #expect(flow.refusal == .missing([.password]))
        #expect(phone.server.calls(to: "sign-in/email").isEmpty)
    }

    nonisolated static let refusals: [(ScriptedServer.Answer, SignInFlow.Refusal)] = [
        (.refused(401, "INVALID_EMAIL_OR_PASSWORD"), .wrongCredentials),
        (.init(body: #"{"twoFactorRedirect":true}"#), .twoStepRequired),
        (.refused(429, "RATE_LIMITED", retryAfter: 61), .rateLimited(account: false, minutes: 2)),
        (.refused(429, "ACCOUNT_RATE_LIMITED", retryAfter: 60), .rateLimited(account: true, minutes: 1)),
        (.refused(429, "RATE_LIMITED", retryAfter: 0), .rateLimited(account: false, minutes: 1)),
        (.refused(429, "RATE_LIMITED"), .rateLimited(account: false, minutes: nil)),
        (.refused(503, "AUTH_UNAVAILABLE"), .unavailable),
        (.refused(403, "INVALID_ORIGIN"), .unavailable),
        (.init(status: 502, body: "<html>"), .failed),
        (.offline, .failed),
    ]

    @Test(arguments: refusals)
    func eachRefusalHasItsReason(answer: ScriptedServer.Answer, refusal: SignInFlow.Refusal) async {
        let accounts = phone.launch()
        phone.server.signIn = answer
        let flow = await phone.signIn(accounts)
        #expect(flow.refusal == refusal)
        #expect(flow.refusals == 1)
        #expect(!flow.isWorking)
        #expect(accounts.active == nil)
        // It stays typed: one wrong letter is not a reason to start over.
        #expect(flow.password == "secret")

        await flow.signIn()
        #expect(flow.refusals == 2)
        phone.server.signIn = .signedIn("t1")
        await flow.signIn()
        #expect(flow.refusal == nil)
        #expect(accounts.active != nil)
    }

    /// Signed in on the server and not on the device is not signed in.
    @Test func aTokenThatCannotBeKeptIsARefusal() async {
        let accounts = phone.launch()
        phone.secrets.isLocked = true
        let flow = await phone.signIn(accounts)
        #expect(flow.refusal == .failed)
        #expect(!flow.isSignedIn)
        #expect(accounts.active == nil)
    }

    @Test func anotherServerStartsOver() async {
        phone.server.signIn = .refused(401, "INVALID_EMAIL_OR_PASSWORD")
        let flow = await phone.signIn(phone.launch())
        flow.changeServer()
        #expect(flow.server == nil)
        #expect(flow.refusal == nil)
        #expect(flow.password.isEmpty)
        #expect(flow.email == "noel@example.org")
    }

    // MARK: The code

    private func atCode(_ kind: BearerSignIn.CodeKind = .totp, _ code: String = "123456",
                        _ accounts: Accounts? = nil) async -> SignInFlow {
        phone.server.signIn = .asksForCode
        let flow = await phone.signIn(accounts ?? phone.launch())
        flow.useCode(kind)
        flow.code = code
        return flow
    }

    private var codesSent: Int { phone.server.requests.count { $0.url!.path.contains("two-factor") } }

    @Test func aRightPasswordAsksForTheCode() async {
        let accounts = phone.launch()
        phone.server.signIn = .asksForCode
        let flow = await phone.signIn(accounts)
        #expect(flow.codeKind == .totp)
        #expect(flow.refusal == nil)
        #expect(!flow.isSignedIn && !flow.isWorking)
        #expect(flow.password.isEmpty)
        #expect(accounts.active == nil)
        #expect(phone.secrets.items.isEmpty, "the challenge is never on the device")
    }

    @Test(arguments: [(BearerSignIn.CodeKind.totp, " 123 456\n", "123456", "verify-totp"),
                      (.backup, " 1b8s-7d77 ", "1b8s-7d77", "verify-backup-code")])
    func theCodeOpensTheAccount(kind: BearerSignIn.CodeKind, typed: String, sent: String, path: String) async throws {
        let accounts = phone.launch()
        let flow = await atCode(kind, typed, accounts)
        await flow.verifyCode()
        #expect(flow.isSignedIn)
        #expect(flow.code.isEmpty)
        #expect(accounts.active?.account.token == "t2")
        let request = try #require(phone.server.calls(to: path).first)
        #expect(request.value(forHTTPHeaderField: "x-stoky-two-factor") == "stoky.two_factor=2fa.sig%3D")
        #expect(try JSONValue.parse(try #require(request.httpBody)) == ["code": .string(sent)])
        #expect(flow.challenge == nil)
    }

    @Test(arguments: [(BearerSignIn.CodeKind.totp, "", SignInFlow.Field.code), (.totp, "12345", .code), (.totp, "1234567", .code),
                      (.totp, "12a456", .code), (.backup, "  ", .backupCode)])
    func whatCannotBeACodeIsNotSent(kind: BearerSignIn.CodeKind, typed: String, field: SignInFlow.Field) async {
        let flow = await atCode(kind, typed)
        await flow.verifyCode()
        #expect(flow.isMissing(field))
        #expect(flow.refusals == 1)
        #expect(codesSent == 0)
    }

    @Test func twoTapsSendOneCode() async {
        let flow = await atCode()
        let gate = Gate()
        phone.server.gate = gate
        async let first: Void = flow.verifyCode()
        async let second: Void = flow.verifyCode()
        await settle()
        #expect(flow.isWorking)
        // Nor is the step left with the answer on its way.
        flow.backToPassword()
        flow.useCode(.backup)
        #expect(flow.codeKind == .totp)
        gate.open()
        _ = await (first, second)
        #expect(codesSent == 1)
        #expect(flow.isSignedIn)
    }

    /// Each keeps the challenge, so the next code can still get in.
    nonisolated static let codeRefusals: [(ScriptedServer.Answer, SignInFlow.Refusal)] = [
        (.refused(401, "INVALID_CODE"), .wrongCode(.totp)),
        (.refused(429, "RATE_LIMITED", retryAfter: 899), .rateLimited(account: false, minutes: 15)),
        (.refused(429, "ACCOUNT_TEMPORARILY_LOCKED", retryAfter: 900), .codeLocked),
        (.refused(429, "TOO_MANY_WRONG_CODES", retryAfter: 86398), .codesSpent),
        (.refused(401, "TWO_FACTOR_UNREADABLE"), .codeUnreadable),
        (.refused(503, "AUTH_UNAVAILABLE"), .unavailable),
        (.init(status: 502, body: "<html>"), .failed),
        (.offline, .failed),
    ]

    @Test(arguments: codeRefusals)
    func aRefusedCodeIsAskedForAgain(answer: ScriptedServer.Answer, refusal: SignInFlow.Refusal) async {
        let flow = await atCode()
        phone.server.code = answer
        await flow.verifyCode()
        #expect(flow.refusal == refusal)
        #expect(flow.refusals == 1)
        #expect(flow.codeKind == .totp)
        #expect(!flow.isWorking)
        // A wrong one is never right later; any other was not even looked at.
        #expect(flow.code.isEmpty == (refusal == .wrongCode(.totp)))

        phone.server.code = .signedIn("t2")
        flow.useCode(.backup)
        #expect(flow.refusal == nil)
        flow.code = "1b8s-7d77"
        await flow.verifyCode()
        #expect(flow.isSignedIn)
    }

    @Test func aWrongBackupCodeStaysTyped() async {
        let flow = await atCode(.backup, "1b8s-7d77")
        phone.server.code = .refused(401, "INVALID_BACKUP_CODE")
        await flow.verifyCode()
        #expect(flow.refusal == .wrongCode(.backup))
        #expect(flow.code == "1b8s-7d77")
    }

    @Test(arguments: [(401, "INVALID_TWO_FACTOR_COOKIE"), (400, "TOO_MANY_ATTEMPTS_REQUEST_NEW_CODE")])
    func aChallengeThatIsGoneGoesBackToThePassword(status: Int, code: String) async {
        let flow = await atCode(.backup)
        phone.server.code = .refused(status, code)
        await flow.verifyCode()
        #expect(flow.codeKind == nil)
        #expect(flow.refusal == .codeExpired)
        #expect(flow.refusals == 1)
        #expect(flow.server != nil)
        #expect(flow.email == "noel@example.org")
        #expect(flow.code.isEmpty)
    }

    /// Signed in on the server and not on the device: the challenge is spent.
    @Test func aTokenThatCannotBeKeptAfterTheCodeStartsOver() async {
        let accounts = phone.launch()
        let flow = await atCode(.totp, "123456", accounts)
        phone.secrets.isLocked = true
        await flow.verifyCode()
        #expect(flow.refusal == .failed)
        #expect(flow.codeKind == nil)
        #expect(!flow.isSignedIn)
        #expect(accounts.active == nil)
    }

    @Test func leavingTheCodeDropsTheChallenge() async {
        for leave in [{ $0.backToPassword() }, { $0.changeServer() }] as [@MainActor (SignInFlow) -> Void] {
            let flow = await atCode()
            #expect(flow.challenge != nil)
            leave(flow)
            #expect(flow.challenge == nil)
            #expect(flow.codeKind == nil)
            #expect(flow.code.isEmpty)
            flow.useCode(.totp)
            #expect(flow.codeKind == nil)
            flow.code = "123456"
            await flow.verifyCode()
            #expect(codesSent == 0)
        }
    }
}
