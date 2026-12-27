import Foundation
import Testing
@testable import StokyAPI
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct BearerSignInTests {
    static let user = #"{"redirect":false,"user":{"id":"cmg1usr","email":"ana@example.org","name":"Ana","emailVerified":false,"image":null}}"#

    private func signIn(_ status: Int, _ body: String, _ headers: [String: String] = [:]) async throws -> BearerSignIn.Outcome {
        try await BearerSignIn.signIn(testServer, email: "ana@example.org", password: "p&ss+word",
                                      over: ScriptedTransport(status: status, body: body, headers: headers))
    }

    @Test func theRequestIsTheNativeContract() async throws {
        let transport = ScriptedTransport(status: 500)
        _ = try await BearerSignIn.signIn(testServer, email: "ana@example.org", password: "p&ss+word", over: transport)
        let request = try #require(transport.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://stoky.example.org/api/auth/sign-in/email")
        #expect(request.bodyJSON == ["email": "ana@example.org", "password": "p&ss+word", "rememberMe": true])
        #expect(request.allHTTPHeaderFields == [
            "Accept": "application/json", "Content-Type": "application/json", "User-Agent": "Stoky/1.0 (iPhone; iOS 26.0)",
        ], "no Cookie, no Origin, no Authorization")
        #expect(!request.httpShouldHandleCookies)
    }

    @Test func aSignInYieldsTheTokenAsItCame() async throws {
        #expect(try await signIn(200, Self.user, ["set-auth-token": "raw.sig%2B%3D"])
            == .signedIn(token: "raw.sig%2B%3D", user: .init(id: "cmg1usr", email: "ana@example.org", name: "Ana")))
    }

    static let asksForCode = #"{"twoFactorRedirect":true,"twoFactorMethods":["totp"]}"#
    /// As it looks behind https.
    static let challenge = "__Secure-stoky.two_factor=2fa-99UXHT1Y.eXs%2BqAxALd%3D"

    @Test func aSecondStepIsNotASignIn() async throws {
        #expect(try await signIn(200, Self.asksForCode, ["x-stoky-two-factor": Self.challenge])
            == .twoStepRequired(challenge: Self.challenge))
        // An older server: no challenge, and the token of a session it has deleted.
        #expect(try await signIn(200, Self.asksForCode, ["set-auth-token": "dead.sig"]) == .twoStepRequired(challenge: nil))
    }

    // MARK: The second step

    private func verify(_ status: Int, _ body: String, _ headers: [String: String] = [:]) async throws -> BearerSignIn.CodeOutcome {
        try await BearerSignIn.verify("123456", .totp, challenge: Self.challenge, on: testServer,
                                      over: ScriptedTransport(status: status, body: body, headers: headers))
    }

    @Test(arguments: [(BearerSignIn.CodeKind.totp, "verify-totp"), (.backup, "verify-backup-code")])
    func theCodeGoesWithTheChallengeAsItCame(_ kind: BearerSignIn.CodeKind, path: String) async throws {
        let transport = ScriptedTransport(status: 500)
        _ = try await BearerSignIn.verify("012345", kind, challenge: Self.challenge, on: testServer, over: transport)
        let request = try #require(transport.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://stoky.example.org/api/auth/two-factor/\(path)")
        #expect(request.bodyJSON == ["code": "012345"])
        let headers = Dictionary(uniqueKeysWithValues: (request.allHTTPHeaderFields ?? [:]).map { ($0.key.lowercased(), $0.value) })
        #expect(headers == [
            "accept": "application/json", "content-type": "application/json", "user-agent": "Stoky/1.0 (iPhone; iOS 26.0)",
            "x-stoky-two-factor": Self.challenge,
        ], "no Cookie, no Origin, no Authorization")
        #expect(!request.httpShouldHandleCookies)
    }

    /// What `contracts/` has not: the limits every sign-in shares, and an answer
    /// that is not Stoky's.
    @Test func whatElseACodeIsAnswered() async throws {
        #expect(try await verify(200, Self.user, ["set-auth-token": "raw.sig%3D"])
            == .signedIn(token: "raw.sig%3D", user: .init(id: "cmg1usr", email: "ana@example.org", name: "Ana")))
        #expect(try await verify(429, #"{"code":"RATE_LIMITED"}"#, ["Retry-After": "899"]) == .rateLimited(retryAfter: 899))
        #expect(try await verify(503, #"{"code":"AUTH_UNAVAILABLE"}"#) == .unavailable)
        #expect(try await verify(403, #"{"code":"INVALID_ORIGIN"}"#) == .unavailable)
        #expect(try await verify(200, Self.user) == .unexpected(status: 200))
        #expect(try await verify(200, "<html></html>", ["set-auth-token": "raw.sig"]) == .unexpected(status: 200))
        #expect(try await verify(502, "Bad Gateway") == .unexpected(status: 502))
        #expect(try await verify(400, #"{"code":"INVALID_REQUEST"}"#) == .unexpected(status: 400))
    }

    @Test(arguments: [(401, "INVALID_EMAIL_OR_PASSWORD"), (400, "INVALID_REQUEST"), (400, "PASSWORD_TOO_LONG"), (400, "INVALID_EMAIL")])
    func wrongCredentials(_ status: Int, code: String) async throws {
        #expect(try await signIn(status, #"{"code":"\#(code)","message":"…"}"#) == .wrongCredentials)
    }

    @Test func rateLimits() async throws {
        #expect(try await signIn(429, #"{"code":"RATE_LIMITED"}"#, ["Retry-After": "840"]) == .rateLimited(account: false, retryAfter: 840))
        #expect(try await signIn(429, #"{"code":"ACCOUNT_RATE_LIMITED"}"#) == .rateLimited(account: true, retryAfter: nil))
    }

    @Test func unavailable() async throws {
        #expect(try await signIn(503, #"{"code":"AUTH_UNAVAILABLE","message":"…"}"#) == .unavailable)
    }

    @Test(arguments: ["INVALID_ORIGIN", "MISSING_OR_NULL_ORIGIN"])
    func forbidden(_ code: String) async throws {
        #expect(try await signIn(403, #"{"code":"\#(code)","message":"…"}"#) == .forbidden)
    }

    /// A portal, a proxy, a refusal nobody knows, and the two halves of a
    /// success without the other.
    @Test func unexpected() async throws {
        #expect(try await signIn(200, "<html></html>") == .unexpected(status: 200))
        #expect(try await signIn(200, "<html></html>", ["set-auth-token": "raw.sig"]) == .unexpected(status: 200))
        #expect(try await signIn(200, Self.user) == .unexpected(status: 200))
        #expect(try await signIn(200, Self.user, ["set-auth-token": ""]) == .unexpected(status: 200))
        #expect(try await signIn(403, "Forbidden by proxy") == .unexpected(status: 403))
        #expect(try await signIn(502, "Bad Gateway") == .unexpected(status: 502))
        #expect(try await signIn(400, #"{"code":"NEW_CODE"}"#) == .unexpected(status: 400))
    }

    @Test func signOutEndsTheSessionItNames() async throws {
        let transport = ScriptedTransport(body: #"{"success":true}"#)
        #expect(try await BearerSignIn.signOut(testServer, token: "raw.sig", over: transport))
        let request = try #require(transport.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://stoky.example.org/api/auth/sign-out")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer raw.sig")
        #expect(request.bodyJSON == [:])

        #expect(try await !BearerSignIn.signOut(testServer, token: "raw.sig", over: ScriptedTransport(status: 502, body: "Bad Gateway")))
        #expect(try await !BearerSignIn.signOut(testServer, token: "raw.sig", over: ScriptedTransport(body: "<html></html>")))
    }
}
