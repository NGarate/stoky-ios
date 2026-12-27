import Foundation
import StokyAPI
@testable import StokyCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A server that answers by path, from a script the test may change as it goes.
@MainActor
final class ScriptedServer: HTTPTransport {
    struct Answer: Sendable {
        var status = 200
        var headers: [String: String] = [:]
        var body = ""
        var failure: URLError.Code?
    }

    var health = Answer(body: #"{"status":"ok"}"#)
    var signIn = Answer.signedIn("t1")
    var signOut = Answer(body: #"{"success":true}"#)
    var me = Answer.me(role: "MEMBER")
    private(set) var requests: [URLRequest] = []

    func calls(to suffix: String) -> [URLRequest] { requests.filter { $0.url!.path.hasSuffix(suffix) } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        let path = request.url!.path
        let answer: Answer
        if path.hasSuffix("health") {
            answer = health
        } else if path.hasSuffix("sign-in/email") {
            answer = signIn
        } else if path.hasSuffix("sign-out") {
            answer = signOut
        } else {
            answer = me
        }
        if let code = answer.failure { throw URLError(code) }
        return (Data(answer.body.utf8), HTTPURLResponse(url: request.url!, statusCode: answer.status,
                                                        httpVersion: "HTTP/1.1", headerFields: answer.headers)!)
    }
}

extension ScriptedServer.Answer {
    static func signedIn(_ token: String, userId: String = "u1") -> Self {
        Self(headers: ["set-auth-token": token],
             body: #"{"user":{"id":"\#(userId)","email":"noel@example.org","name":"Noel"}}"#)
    }

    static func refused(_ status: Int, _ code: String, retryAfter: Int? = nil) -> Self {
        Self(status: status, headers: retryAfter.map { ["Retry-After": "\($0)"] } ?? [:], body: #"{"code":"\#(code)"}"#)
    }

    static func me(role: String, name: String = "Noel") -> Self {
        Self(body: """
        {"result":{"data":{"json":{"id":"u1","email":"noel@example.org","name":"\(name)","locale":"es",\
        "snackbarDuration":"long","role":"\(role)","household":{"id":"h1","name":"Casa"},"twoFactorEnabled":false}}}}
        """)
    }

    static let ended = Self(status: 401, body: """
    {"error":{"json":{"message":"Not signed in","code":-32001,"data":{"code":"UNAUTHORIZED","httpStatus":401,"path":"auth.me"}}}}
    """)

    static let offline = Self(failure: .notConnectedToInternet)
}

@MainActor
final class MemorySecrets: SecretStore {
    struct Locked: Error {}
    var items: [String: Data] = [:]
    var isLocked = false

    private func read() throws -> [String: Data] {
        if isLocked { throw Locked() }
        return items
    }

    func keys() throws -> [String] { try Array(read().keys) }
    func get(_ key: String) throws -> Data? { try read()[key] }
    func set(_ data: Data, for key: String) throws { _ = try read(); items[key] = data }
    func remove(_ key: String) throws { _ = try read(); items[key] = nil }
}

/// One phone: what it keeps survives a relaunch of the app, `launch` is one.
@MainActor
final class SignInPhone {
    let secrets = MemorySecrets()
    let server = ScriptedServer()
    private(set) var transports = 0
    private let suite = "session-tests-\(UUID().uuidString)"
    var defaults: UserDefaults { UserDefaults(suiteName: suite)! }

    deinit { UserDefaults.standard.removePersistentDomain(forName: suite) }

    func launch() -> Accounts {
        let accounts = Accounts(secrets: secrets, defaults: defaults, userAgent: "Stoky/1.0 (iPhone; iOS 26.0)") { [self] in
            transports += 1
            return server
        }
        accounts.load()
        return accounts
    }

    /// Through the form, as a person does it.
    @discardableResult
    func signIn(_ accounts: Accounts, at address: String = "https://stoky.example.org",
                again session: AccountSession? = nil) async -> SignInFlow {
        let flow = accounts.signIn(again: session)
        if flow.server == nil {
            flow.address = address
            await flow.checkAddress()
        }
        flow.email = "noel@example.org"
        flow.password = "secret"
        await flow.signIn()
        return flow
    }
}
