import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Where a Stoky server is and how this app identifies itself to it.
public struct ServerConfiguration: Hashable, Sendable {
    /// The origin the operator published, e.g. `https://stoky.example.org`.
    /// Never ends in a slash; `/api/trpc` and `/api/auth` hang off it.
    public var baseURL: URL
    public var userAgent: String

    public init(baseURL: URL, userAgent: String) {
        var normalized = baseURL.absoluteString
        while normalized.hasSuffix("/") { normalized.removeLast() }
        self.baseURL = URL(string: normalized) ?? baseURL
        self.userAgent = userAgent
    }

    /// `Stoky/1.0 (iPhone; iOS 26.0)`. The server names a session from it
    /// (`stoky/src/lib/auth/device-label.ts` looks for `Stoky/` and for
    /// `iPhone` or `iPad`); anything else shows as unknown in "Tus dispositivos".
    public static func userAgent(appVersion: String, model: String, osVersion: String) -> String {
        "Stoky/\(appVersion) (\(model); iOS \(osVersion))"
    }

    var trpcEndpoint: URL { baseURL.appendingPathComponent("api/trpc") }
    var authEndpoint: URL { baseURL.appendingPathComponent("api/auth") }
    var healthEndpoint: URL { baseURL.appendingPathComponent("api/health") }

    /// Every request to a Stoky server starts here: a GET, or a JSON POST when
    /// there is a body.
    func request(_ url: URL, body: Data? = nil, timeout: TimeInterval = 15) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        // The server withholds the bearer token from a sign-in that carries any
        // cookie, and hands out `stoky_device` on calls without one.
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }
}

/// Something that performs an HTTP request. `URLSession` in the app; a
/// scripted double in tests.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

extension URLSession: HTTPTransport {
    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        return (data, http)
    }
}
