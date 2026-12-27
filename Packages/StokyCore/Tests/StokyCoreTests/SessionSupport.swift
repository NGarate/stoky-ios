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
    var code = Answer.signedIn("t2")
    var signOut = Answer(body: #"{"success":true}"#)
    var me = Answer.me(role: "MEMBER")
    /// By procedure; one that is not here succeeds.
    var answers: [String: Answer] = [:]
    /// Holds the changes sent until it is opened.
    var gate: Gate?
    private(set) var requests: [URLRequest] = []

    /// The `id`, `productId` or `barcode` of each change that arrived.
    var changes: [String] {
        requests.filter { $0.httpMethod == "POST" }.compactMap { request in
            let input = request.httpBody.flatMap { try? JSONValue.parse($0) }?["json"]
            return (input?["id"] ?? input?["productId"] ?? input?["barcode"])?.stringValue
        }
    }

    func calls(to suffix: String) -> [URLRequest] { requests.filter { $0.url!.path.hasSuffix(suffix) } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        let path = request.url!.path
        let answer: Answer
        if path.hasSuffix("health") {
            answer = health
        } else if path.hasSuffix("sign-in/email") {
            answer = signIn
        } else if path.contains("two-factor/verify-") {
            await gate?.pass()
            answer = code
        } else if path.hasSuffix("sign-out") {
            answer = signOut
        } else if path.hasSuffix("auth.me") {
            answer = me
        } else {
            await gate?.pass()
            answer = answers[request.url!.lastPathComponent] ?? .ok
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

    static let asksForCode = Self(headers: ["x-stoky-two-factor": "stoky.two_factor=2fa.sig%3D"],
                                  body: #"{"twoFactorRedirect":true,"twoFactorMethods":["totp"]}"#)

    static func refused(_ status: Int, _ code: String, retryAfter: Int? = nil) -> Self {
        Self(status: status, headers: retryAfter.map { ["Retry-After": "\($0)"] } ?? [:], body: #"{"code":"\#(code)"}"#)
    }

    static let ok = Self(body: #"{"result":{"data":{"json":{"success":true}}}}"#)

    static func refusal(_ status: Int, _ message: String = "no") -> Self {
        Self(status: status, body: """
        {"error":{"json":{"message":"\(message)","code":-32000,"data":{"code":"X","httpStatus":\(status)}}}}
        """)
    }

    static func me(role: String, name: String = "Noel", duration: String = "long") -> Self {
        Self(body: """
        {"result":{"data":{"json":{"id":"u1","email":"noel@example.org","name":"\(name)","locale":"es",\
        "snackbarDuration":"\(duration)","role":"\(role)","household":{"id":"h1","name":"Casa"},"twoFactorEnabled":false}}}}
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

/// A clock that moves only when told to.
@MainActor
final class HandClock {
    private(set) var now = Date(timeIntervalSince1970: 1_800_000_000)
    /// The waits that have not ended.
    private(set) var waits: [TimeInterval] = []

    var timing: Timing {
        var timing = Timing()
        timing.now = { [self] in now }
        timing.sleep = { [self] seconds in
            let end = now + seconds
            waits.append(seconds)
            defer { waits.remove(at: waits.firstIndex(of: seconds)!) }
            while now < end { try await Task.sleep(for: .milliseconds(1)) }
        }
        return timing
    }

    func advance(_ seconds: TimeInterval) async {
        // What was just set begins to wait first.
        await settle()
        now += seconds
        await settle()
    }
}

/// Lets everything that can happen now happen. Turns and not one long wait: the
/// other tests share the main actor, and what this waits for queues behind them
/// as many times as it does.
@MainActor
func settle() async {
    for _ in 0..<40 {
        await Task.detached {}.value
        try? await Task.sleep(for: .milliseconds(1))
    }
}

/// One phone: what it keeps survives a relaunch of the app, `launch` is one.
@MainActor
final class SignInPhone {
    let secrets = MemorySecrets()
    let clock = HandClock()
    let root = FileManager.default.temporaryDirectory.appending(path: "stoky-\(UUID().uuidString)")
    let server = ScriptedServer()
    private(set) var transports = 0
    private let suite = "session-tests-\(UUID().uuidString)"
    var defaults: UserDefaults { UserDefaults(suiteName: suite)! }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    func launch() -> Accounts {
        let accounts = Accounts(secrets: secrets, defaults: defaults, userAgent: "Stoky/1.0 (iPhone; iOS 26.0)",
                                root: root, timing: clock.timing) { [self] in
            transports += 1
            return server
        }
        accounts.load()
        return accounts
    }

    /// An account that is in and knows its household and role.
    func session(role: String = "MEMBER") async throws -> AccountSession {
        server.me = .me(role: role)
        let accounts = launch()
        await signIn(accounts)
        let session = accounts.active!
        try await session.refresh()
        return session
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

@MainActor
extension AccountSession {
    @discardableResult
    func tick(_ item: String, undo: Bool = true) -> UUID? {
        write(Procedures.Shopping.updateItem, UpdateShoppingItemInput(id: item, isChecked: true),
              "offline.tickedOff", ["name": .string(item)], undo: undo)
    }

    @discardableResult
    func consume(_ product: String, _ quantity: Double = 1) -> UUID? {
        write(Procedures.Inventory.consumeStock, ConsumeStockInput(productId: product, quantity: quantity, unit: "L"),
              "offline.usedUp", ["quantity": .number(quantity), "unit": "L", "name": .string(product)], undo: false)
    }

    var pending: [String] { queue.pendingNames }
    var failed: [String] { queue.failedNames }
}
