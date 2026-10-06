import Foundation
import StokyAPI
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// What the setup screen learns from `/api/health` before asking for a
/// password: whether the URL is a Stoky server at all, whether it is healthy,
/// and (after PLAN Phase 0) which version and capabilities it has.
struct ServerProbe: Sendable {
    enum Outcome: Equatable, Sendable {
        case stoky(status: String, version: String?, capabilities: Set<String>)
        /// Reached something, but it does not answer like Stoky.
        case notStoky(status: Int)
        /// TLS failed. Almost always a private CA the phone does not trust;
        /// the screen links the certificate page of the docs.
        case untrusted
        case unreachable(String)
    }

    let transport: HTTPTransport

    func probe(_ url: URL) async -> Outcome {
        let server = ServerConfiguration(baseURL: url)
        var request = URLRequest(url: server.healthEndpoint)
        request.timeoutInterval = 8
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await transport.send(request)
            guard let body = try? JSONValue.parse(data), let status = body["status"]?.stringValue else {
                return .notStoky(status: response.statusCode)
            }
            let capabilities: Set<String> = {
                if case .array(let items)? = body["capabilities"] { return Set(items.compactMap(\.stringValue)) }
                return []
            }()
            return .stoky(status: status, version: body["version"]?.stringValue, capabilities: capabilities)
        } catch let error as URLError where error.code == .serverCertificateUntrusted
            || error.code == .serverCertificateHasBadDate
            || error.code == .serverCertificateHasUnknownRoot
            || error.code == .serverCertificateNotYetValid {
            return .untrusted
        } catch {
            return .unreachable(error.localizedDescription)
        }
    }

    /// `stoky.example.org` → `https://stoky.example.org`; a bare LAN address
    /// or `localhost` keeps `http://` since `NSAllowsLocalNetworking` permits
    /// it and the development server has no certificate.
    static func normalize(_ text: String) -> URL? {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        if !trimmed.contains("://") {
            let host = trimmed.split(separator: "/").first.map(String.init) ?? trimmed
            let hostOnly = host.split(separator: ":").first.map(String.init) ?? host
            let isLocal = hostOnly == "localhost" || hostOnly.hasSuffix(".local")
                || hostOnly.hasPrefix("192.168.") || hostOnly.hasPrefix("10.")
                || hostOnly.range(of: #"^172\.(1[6-9]|2\d|3[01])\."#, options: .regularExpression) != nil
            trimmed = (isLocal ? "http://" : "https://") + trimmed
        }
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard let url = URL(string: trimmed), url.host != nil else { return nil }
        return url
    }
}
