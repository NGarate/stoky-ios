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
}
