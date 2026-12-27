import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public extension URLSession {
    /// One account's connection to its server. It keeps no cookie, no answer
    /// and no credential: a stored `stoky_device` would make the server
    /// withhold the token at the next sign-in, and everything else that is
    /// kept is kept per account, elsewhere.
    static func stoky() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        return URLSession(configuration: configuration, delegate: SameOriginRedirects(), delegateQueue: nil)
    }
}

/// Follows a redirect only within the origin that was asked: past it, a
/// password or a token would go to a server nobody typed. A refused redirect
/// is itself the answer, a 3xx that is not Stoky's.
final class SameOriginRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        let asked = task.originalRequest?.url?.origin
        completionHandler(asked != nil && request.url?.origin == asked ? request : nil)
    }
}

extension URL {
    /// The part of an origin a person recognises: the host, and its port if any.
    public var serverName: String {
        [host, port.map(String.init)].compactMap(\.self).joined(separator: ":")
    }

    /// Scheme, host and port, one spelling for each: lower case, and no port
    /// when it is the scheme's own.
    var origin: URL? {
        guard var parts = URLComponents(url: self, resolvingAgainstBaseURL: true),
              let scheme = parts.scheme?.lowercased(), let host = parts.host?.lowercased(), !host.isEmpty else { return nil }
        parts.scheme = scheme
        parts.host = host
        if parts.port == (scheme == "https" ? 443 : 80) { parts.port = nil }
        parts.user = nil
        parts.password = nil
        parts.path = ""
        parts.query = nil
        parts.fragment = nil
        return parts.url
    }
}
