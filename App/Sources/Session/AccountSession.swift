import Foundation
import Observation
import StokyAPI

/// The live connection for one account: a `TRPCClient` built for its auth
/// method, and the sign-in flows that produce the secret it needs.
///
/// Phase 2 adds the GRDB read cache and the write queue beside the client;
/// Phase 4 wires 401 handling (bearer: prompt once, keep the queue; cookie:
/// silent re-sign-in from the Keychain, then prompt).
@MainActor
@Observable
final class AccountSession {
    let account: Account
    let client: TRPCClient
    private let urlSession: URLSession

    init(account: Account, secret: Data?) {
        self.account = account
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        configuration.httpCookieAcceptPolicy = .always
        urlSession = URLSession(configuration: configuration)

        let authorizer: RequestAuthorizer
        switch account.authMethod {
        case .deviceToken:
            authorizer = BearerAuthorizer(token: String(decoding: secret ?? Data(), as: UTF8.self))
        case .sessionCookie:
            if let secret, let cookies = try? JSONDecoder().decode([StoredCookie].self, from: secret) {
                for cookie in cookies.compactMap(\.httpCookie) {
                    configuration.httpCookieStorage?.setCookie(cookie)
                }
            }
            authorizer = CookieAuthorizer()
        }
        client = TRPCClient(server: account.server, transport: urlSession, authorizer: authorizer)
    }

    // MARK: Sign-in flows

    enum SignInError: Error, Equatable {
        case invalidCredentials
        case rateLimited
        case serverUnavailable
        case unexpected(String)
    }

    /// The cookie flow (`CredentialsSignIn`), used while the server lacks
    /// device tokens. Returns the cookies to keep in the Keychain and the
    /// signed-in user's id.
    static func signInWithCookie(server: ServerConfiguration, email: String, password: String,
                                 session: URLSession) async throws -> (userId: String, secret: Data) {
        let (csrfData, _) = try await session.send(CredentialsSignIn.csrfRequest(server))
        let csrf = try CredentialsSignIn.csrfToken(from: csrfData)
        let (signInData, _) = try await session.send(
            CredentialsSignIn.signInRequest(server, email: email, password: password, csrfToken: csrf))
        switch try CredentialsSignIn.outcome(from: signInData) {
        case .signedIn: break
        case .invalidCredentials: throw SignInError.invalidCredentials
        case .rateLimited: throw SignInError.rateLimited
        case .unavailable: throw SignInError.serverUnavailable
        case .unknown(let code): throw SignInError.unexpected(code)
        }
        let (sessionData, _) = try await session.send(CredentialsSignIn.sessionRequest(server))
        guard let current = try CredentialsSignIn.session(from: sessionData) else {
            throw SignInError.unexpected("no session after sign-in")
        }
        let cookies = (session.configuration.httpCookieStorage?.cookies(for: server.baseURL) ?? [])
            .filter { $0.name.hasSuffix("authjs.session-token") }
            .map(StoredCookie.init)
        return (current.userId, try JSONEncoder().encode(cookies))
    }
}

/// `HTTPCookie` is not `Codable`; this is the part of it worth keeping.
struct StoredCookie: Codable {
    var name: String
    var value: String
    var domain: String
    var path: String
    var expires: Date?
    var secure: Bool

    init(_ cookie: HTTPCookie) {
        name = cookie.name
        value = cookie.value
        domain = cookie.domain
        path = cookie.path
        expires = cookie.expiresDate
        secure = cookie.isSecure
    }

    var httpCookie: HTTPCookie? {
        var properties: [HTTPCookiePropertyKey: Any] = [
            .name: name, .value: value, .domain: domain, .path: path,
        ]
        if let expires { properties[.expires] = expires }
        if secure { properties[.secure] = "TRUE" }
        return HTTPCookie(properties: properties)
    }
}
