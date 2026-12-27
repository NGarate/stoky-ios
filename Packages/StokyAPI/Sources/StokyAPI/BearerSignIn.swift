import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The session token on every request: `Authorization: Bearer <token>`.
public struct BearerAuthorizer: RequestAuthorizer {
    let token: String

    public init(token: String) { self.token = token }

    public func authorizationHeaders() async -> [String: String] {
        ["Authorization": "Bearer \(token)"]
    }
}

/// Signing in and out as a native client: `stoky/SECURITY.md`, "A native client
/// signs in with a bearer token", held there by
/// `src/__tests__/integration/bearer.test.ts`.
///
/// There is no refresh. The token does not change while its session lives; a
/// 401 from any call means the session has ended and the password is asked for
/// again.
public enum BearerSignIn {
    /// Who signed in, from the body of the answer. The rest is `auth.me`'s.
    public struct User: Codable, Hashable, Sendable {
        public var id: String
        public var email: String
        public var name: String
    }

    public enum Outcome: Equatable, Sendable {
        /// The token goes to the Keychain as it came, percent-encoding included.
        case signedIn(token: String, user: User)
        /// Which of the two was wrong is never said, a malformed address included.
        case wrongCredentials
        /// The password was right and the account asks for a second step, which
        /// `verify` takes with this challenge: opaque, good for ten minutes, a
        /// credential that is never stored or logged. Without one the server is
        /// older than `x-stoky-two-factor` and only the web can sign in.
        case twoStepRequired(challenge: String?)
        /// The address's budget, shared by everybody behind it, or the account's.
        case rateLimited(account: Bool, retryAfter: Int?)
        /// The server's limiter or its configuration is down. Try later.
        case unavailable
        /// 403: the server took the request for a browser's from another site.
        case forbidden
        /// Not an answer Stoky's sign-in gives: a portal, a proxy, another server.
        case unexpected(status: Int)
    }

    /// What a code is, and the endpoint that takes it.
    public enum CodeKind: String, Sendable {
        case totp = "verify-totp"
        case backup = "verify-backup-code"
    }

    public enum CodeOutcome: Equatable, Sendable {
        case signedIn(token: String, user: User)
        /// Wrong, or right and already used. The challenge takes four more.
        case wrongCode
        /// The challenge is gone: ten minutes, five wrong codes, a new password.
        case startAgain
        /// The address's budget, which the password step spends from too.
        case rateLimited(retryAfter: Int?)
        /// Ten wrong in a row, of either kind: a quarter of an hour for both.
        case accountLocked
        /// A day's worth of wrong authenticator codes. A backup code still works.
        case codesSpent
        /// The server can no longer read the authenticator's secret. A backup
        /// code still works.
        case unreadable
        /// The limiter or the server's configuration.
        case unavailable
        case unexpected(status: Int)
    }

    /// Throws only what the transport throws: the request was not answered.
    public static func signIn(_ server: ServerConfiguration, email: String, password: String,
                              over transport: any HTTPTransport) async throws -> Outcome {
        let (data, response) = try await transport.send(request(server, email: email, password: password))
        return outcome(of: data, response)
    }

    /// The second step. Throws as `signIn` does.
    public static func verify(_ code: String, _ kind: CodeKind, challenge: String, on server: ServerConfiguration,
                              over transport: any HTTPTransport) async throws -> CodeOutcome {
        var request = server.request(server.authEndpoint.appendingPathComponent("two-factor/\(kind.rawValue)"),
                                     body: try JSONValue.object(["code": .string(code)]).serialized())
        // As it came, byte for byte, and never beside a cookie, which would silence it.
        request.setValue(challenge, forHTTPHeaderField: challengeHeader)
        let (data, response) = try await transport.send(request)
        return codeOutcome(of: data, response)
    }

    private static let challengeHeader = "x-stoky-two-factor"

    /// Whether the server has ended the session. When it has not, or this
    /// throws, the session outlives the sign-out until it expires.
    @discardableResult
    public static func signOut(_ server: ServerConfiguration, token: String,
                               over transport: any HTTPTransport) async throws -> Bool {
        let (data, response) = try await transport.send(signOutRequest(server, token: token))
        return response.statusCode == 200 && (try? JSONValue.parse(data))?["success"] == true
    }

    static func request(_ server: ServerConfiguration, email: String, password: String) throws -> URLRequest {
        // `rememberMe` must be the literal `true`: anything else is a browser
        // session, ended by fifteen idle minutes.
        let body: JSONValue = ["email": .string(email), "password": .string(password), "rememberMe": true]
        return server.request(server.authEndpoint.appendingPathComponent("sign-in/email"), body: try body.serialized())
    }

    static func signOutRequest(_ server: ServerConfiguration, token: String) -> URLRequest {
        var request = server.request(server.authEndpoint.appendingPathComponent("sign-out"), body: Data("{}".utf8))
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    /// `CODES` in `stoky/src/lib/auth/client.ts`, read the same way: the code
    /// decides, and one that is not listed is unexpected.
    static func outcome(of data: Data, _ response: HTTPURLResponse) -> Outcome {
        let status = response.statusCode
        let body = try? JSONValue.parse(data)
        if status == 200 {
            // First: an older server sends a token with this too, and it is dead.
            if body?["twoFactorRedirect"] == true {
                return .twoStepRequired(challenge: response.value(forHTTPHeaderField: challengeHeader))
            }
            guard let (token, user) = session(in: data, response) else { return .unexpected(status: status) }
            return .signedIn(token: token, user: user)
        }
        switch (status, body?["code"]?.stringValue) {
        case (_, "INVALID_EMAIL_OR_PASSWORD"), (_, "PASSWORD_TOO_LONG"), (_, "INVALID_EMAIL"), (_, "INVALID_REQUEST"):
            return .wrongCredentials
        case (_, "RATE_LIMITED"): return .rateLimited(account: false, retryAfter: response.retryAfter)
        case (_, "ACCOUNT_RATE_LIMITED"): return .rateLimited(account: true, retryAfter: response.retryAfter)
        case (_, "AUTH_UNAVAILABLE"): return .unavailable
        case (403, .some): return .forbidden
        default: return .unexpected(status: status)
        }
    }

    /// `SECOND_STEP_CODES` there.
    static func codeOutcome(of data: Data, _ response: HTTPURLResponse) -> CodeOutcome {
        let status = response.statusCode
        if status == 200 {
            guard let (token, user) = session(in: data, response) else { return .unexpected(status: status) }
            return .signedIn(token: token, user: user)
        }
        return switch (try? JSONValue.parse(data))?["code"]?.stringValue {
        case "INVALID_CODE", "INVALID_BACKUP_CODE": .wrongCode
        case "INVALID_TWO_FACTOR_COOKIE", "TOO_MANY_ATTEMPTS_REQUEST_NEW_CODE": .startAgain
        case "RATE_LIMITED": .rateLimited(retryAfter: response.retryAfter)
        case "ACCOUNT_TEMPORARILY_LOCKED": .accountLocked
        case "TOO_MANY_WRONG_CODES": .codesSpent
        case "TWO_FACTOR_UNREADABLE": .unreadable
        case "AUTH_UNAVAILABLE", "INVALID_ORIGIN", "MISSING_OR_NULL_ORIGIN": .unavailable
        default: .unexpected(status: status)
        }
    }

    private static func session(in data: Data, _ response: HTTPURLResponse) -> (token: String, user: User)? {
        struct Success: Decodable { var user: User }
        guard let token = response.value(forHTTPHeaderField: "set-auth-token"), !token.isEmpty,
              let success = try? JSONDecoder().decode(Success.self, from: data) else { return nil }
        return (token, success.user)
    }
}
