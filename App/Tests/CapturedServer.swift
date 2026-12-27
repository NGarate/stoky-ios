import Foundation
import StokyAPI
import StokyCore
import Testing

/// The server of `contracts/`: each procedure answers what the real one did.
@MainActor
final class CapturedServer: HTTPTransport {
    /// What was asked and no capture answers.
    private(set) var unanswered: [String] = []
    private(set) var lastAsked = ContinuousClock.now
    var isReachable = true
    var asksForCode = false
    /// Procedures to answer with another capture than their own.
    var captures: [String: String] = [:]

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lastAsked = .now
        guard isReachable else { throw URLError(.notConnectedToInternet) }
        let url = request.url!
        let body: Data? = switch url.lastPathComponent {
        case "health": Data(#"{"status":"ok"}"#.utf8)
        case "email": try signIn(asksForCode ? "auth.sign-in.two-factor" : "auth.sign-in")
        case let procedure: capture(captures[procedure] ?? procedure)
        }
        if body == nil { unanswered.append(url.path) }
        let response = HTTPURLResponse(url: url, statusCode: body == nil ? 404 : 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["set-auth-token": "token", "x-stoky-two-factor": "challenge"])!
        return (body ?? Data(), response)
    }

    private func capture(_ name: String) -> Data? {
        Bundle(for: CapturedServer.self).url(forResource: name, withExtension: "json", subdirectory: "contracts")
            .flatMap { try? Data(contentsOf: $0) }
    }

    /// These captures wrap their body with the status and the headers.
    private func signIn(_ name: String) throws -> Data? {
        guard let whole = capture(name),
              let exchange = try JSONSerialization.jsonObject(with: whole) as? [String: Any],
              let body = exchange["body"] else { return nil }
        return try JSONSerialization.data(withJSONObject: body)
    }
}

/// The Keychain for a test: gone with it.
final class MemorySecrets: SecretStore {
    private var items: [String: Data] = [:]

    func keys() -> [String] { Array(items.keys) }
    func get(_ key: String) -> Data? { items[key] }
    func set(_ data: Data, for key: String) { items[key] = data }
    func remove(_ key: String) { items[key] = nil }
}

/// An iPhone with the app installed. What it keeps, on the disk where the app
/// keeps it, survives a relaunch: `launch` is one.
final class TestPhone {
    let server = CapturedServer()
    private let secrets = MemorySecrets()
    private let name = "test-\(UUID().uuidString)"
    private var root: URL { .applicationSupportDirectory.appending(path: name) }

    func launch() -> Accounts {
        let accounts = Accounts(secrets: secrets, defaults: UserDefaults(suiteName: name)!,
                                userAgent: "Stoky/1.0 (iPhone; iOS 26.0)", root: root) { [server] in server }
        accounts.load()
        return accounts
    }

    /// The form's first step: which server.
    func addressed(_ accounts: Accounts) async -> SignInFlow {
        let flow = accounts.signIn()
        flow.address = "stoky.example.org"
        await flow.checkAddress()
        return flow
    }

    /// Through the form, and with the household and the role known.
    func signIn(_ accounts: Accounts) async throws -> AccountSession {
        let flow = await addressed(accounts)
        flow.email = "olivia@example.com"
        flow.password = "secret"
        await flow.signIn()
        let session = try #require(accounts.active)
        try await session.refresh()
        return session
    }

    func wipe() {
        UserDefaults.standard.removePersistentDomain(forName: name)
        try? FileManager.default.removeItem(at: root)
    }
}
