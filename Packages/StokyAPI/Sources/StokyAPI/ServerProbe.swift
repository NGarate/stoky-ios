import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// What the setup screen learns from `/api/health` before asking for a
/// password: whether the address is a Stoky server at all, and whether it is
/// healthy. The endpoint says no more than that on purpose
/// (`stoky/src/app/api/health/route.ts`).
public enum ServerProbe {
    public enum Outcome: Equatable, Sendable {
        /// `isHealthy` is false when its database, cache or signing key is not
        /// answering: signing in will fail until it is.
        case stoky(isHealthy: Bool)
        /// Reached something, but it does not answer like Stoky.
        case notStoky(status: Int)
        /// TLS failed. Almost always a private CA the phone does not trust.
        case untrusted
        case unreachable(String)
    }

    public static func probe(_ server: ServerConfiguration, over transport: any HTTPTransport) async -> Outcome {
        do {
            let (data, response) = try await transport.send(server.request(server.healthEndpoint, timeout: 8))
            switch (try? JSONValue.parse(data))?["status"] {
            case "ok": return .stoky(isHealthy: true)
            case "degraded": return .stoky(isHealthy: false)
            default: return .notStoky(status: response.statusCode)
            }
        } catch let error as URLError where error.code == .serverCertificateUntrusted
            || error.code == .serverCertificateHasBadDate
            || error.code == .serverCertificateHasUnknownRoot
            || error.code == .serverCertificateNotYetValid {
            return .untrusted
        } catch {
            return .unreachable(error.localizedDescription)
        }
    }

    /// The origin of what a person typed or pasted: scheme, host and port, no
    /// path. Plain HTTP only for an address on the local network, which is all
    /// `NSAllowsLocalNetworking` lets through and where a server has no
    /// certificate: `http://` in front of a public name becomes `https://`.
    public static func normalize(_ text: String) -> URL? {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasScheme = typed.contains("://")
        guard var components = URLComponents(string: hasScheme ? typed : "https://" + typed),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host?.lowercased(), !host.isEmpty else { return nil }
        components.scheme = isLocal(host) && !(hasScheme && scheme == "https") ? "http" : "https"
        components.host = host
        components.user = nil
        components.password = nil
        components.path = ""
        components.query = nil
        components.fragment = nil
        return components.url
    }

    /// A name without a dot, `.local`, or an address in a range that is never
    /// public, Tailscale's 100.64.0.0/10 among them. Octets, not prefixes:
    /// `10.example.com` is somebody's public name.
    private static func isLocal(_ host: String) -> Bool {
        if host.contains(":") {
            return ["::1", "fe80:", "fc", "fd"].contains { host.drop { $0 == "[" }.hasPrefix($0) }
        }
        if !host.contains(".") || host.hasSuffix(".local") { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        let octets = parts.compactMap { UInt8($0) }
        guard parts.count == 4, octets.count == 4 else { return false }
        switch (octets[0], octets[1]) {
        case (10, _), (127, _), (192, 168), (172, 16...31), (169, 254), (100, 64...127): return true
        default: return false
        }
    }
}
