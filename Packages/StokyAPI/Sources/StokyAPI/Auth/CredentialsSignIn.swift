import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Signing in the way the web does, against an unmodified Stoky server.
///
/// Stoky's Auth.js is configured with a Credentials provider and a JWT
/// session (`stoky/src/lib/auth.ts`). There is no token endpoint, so a native
/// client has to walk the browser's own steps:
///
/// 1. `GET /api/auth/csrf` → `{csrfToken}` and the CSRF cookie.
/// 2. `POST /api/auth/callback/credentials` as a form, with that token and
///    `X-Auth-Return-Redirect: 1` so the answer is JSON `{url}` instead of a
///    302 the client would have to stop following.
/// 3. The session cookie arrives on success; `GET /api/auth/session` reads
///    the user back and, as a side effect, slides the 15-minute expiry.
///
/// The functions here build the requests and read the answers; they do no
/// I/O, so they are tested with fixtures. `CookieSession` in the app owns the
/// cookie jar and the keep-alive. This path is the fallback once the server
/// grows device tokens (`docs/PLAN.md`, Phase 0): it stays for servers that
/// have not upgraded.
public enum CredentialsSignIn {
    public enum Outcome: Equatable, Sendable {
        case signedIn
        /// `code=credentials`: wrong email or password.
        case invalidCredentials
        /// `code=rate_limited`: 5 per IP or 10 per account in 15 minutes.
        case rateLimited
        /// `code=auth_unavailable`: Valkey down, the limiter fails closed.
        case unavailable
        case unknown(String)
    }

    public static func csrfRequest(_ server: ServerConfiguration) -> URLRequest {
        var request = URLRequest(url: server.authEndpoint.appendingPathComponent("csrf"))
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(server.userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    public static func csrfToken(from data: Data) throws -> String {
        guard let token = try JSONValue.parse(data)["csrfToken"]?.stringValue, !token.isEmpty else {
            throw Failure.noCSRFToken
        }
        return token
    }

    public static func signInRequest(_ server: ServerConfiguration, email: String, password: String,
                                     csrfToken: String) -> URLRequest {
        var request = URLRequest(url: server.authEndpoint.appendingPathComponent("callback/credentials"))
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("1", forHTTPHeaderField: "X-Auth-Return-Redirect")
        request.setValue(server.userAgent, forHTTPHeaderField: "User-Agent")
        request.httpBody = formEncode([
            ("email", email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()),
            ("password", password),
            ("csrfToken", csrfToken),
            ("callbackUrl", server.baseURL.absoluteString + "/"),
        ])
        return request
    }

    /// Reads `{url}`: a URL back on `/login` with `error=` is a refusal, and
    /// its `code` says which; anything else means the cookie was set.
    public static func outcome(from data: Data) throws -> Outcome {
        guard let urlString = try JSONValue.parse(data)["url"]?.stringValue,
              let components = URLComponents(string: urlString) else {
            throw Failure.noRedirectURL
        }
        let items = components.queryItems ?? []
        guard items.contains(where: { $0.name == "error" }) else { return .signedIn }
        switch items.first(where: { $0.name == "code" })?.value {
        case "credentials": return .invalidCredentials
        case "rate_limited": return .rateLimited
        case "auth_unavailable": return .unavailable
        case let other: return .unknown(other ?? "")
        }
    }

    public static func sessionRequest(_ server: ServerConfiguration) -> URLRequest {
        var request = URLRequest(url: server.authEndpoint.appendingPathComponent("session"))
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(server.userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    public struct Session: Equatable, Sendable {
        public var userId: String
        public var email: String?
        public var expires: Date
    }

    /// `null` or `{}` means no session; the cookie is gone or expired.
    public static func session(from data: Data) throws -> Session? {
        let body = try JSONValue.parse(data)
        guard let user = body["user"], let id = user["id"]?.stringValue else { return nil }
        guard let raw = body["expires"]?.stringValue, let expires = ISO8601.date(raw) else {
            throw Failure.noExpiry
        }
        return Session(userId: id, email: user["email"]?.stringValue, expires: expires)
    }

    public static func signOutRequest(_ server: ServerConfiguration, csrfToken: String) -> URLRequest {
        var request = URLRequest(url: server.authEndpoint.appendingPathComponent("signout"))
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "X-Auth-Return-Redirect")
        request.setValue(server.userAgent, forHTTPHeaderField: "User-Agent")
        request.httpBody = formEncode([("csrfToken", csrfToken)])
        return request
    }

    public enum Failure: Error, Equatable, Sendable {
        case noCSRFToken
        case noRedirectURL
        case noExpiry
    }

    static func formEncode(_ fields: [(String, String)]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let body = fields.map { name, value in
            let encoded = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
            return "\(name)=\(encoded)"
        }.joined(separator: "&")
        return Data(body.utf8)
    }
}
