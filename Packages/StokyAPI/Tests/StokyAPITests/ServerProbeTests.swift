import Foundation
import Testing
@testable import StokyAPI
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct ServerProbeTests {
    @Test(arguments: [
        (200, #"{"status":"ok"}"#, ServerProbe.Outcome.stoky(isHealthy: true)),
        (503, #"{"status":"degraded"}"#, .stoky(isHealthy: false)),
        (200, #"{"status":"UP"}"#, .notStoky(status: 200)),
        (404, "Not Found", .notStoky(status: 404)),
    ])
    func answers(_ status: Int, body: String, outcome: ServerProbe.Outcome) async {
        let transport = ScriptedTransport(status: status, body: body)
        #expect(await ServerProbe.probe(testServer, over: transport) == outcome)
        #expect(transport.requests.first?.url?.absoluteString == "https://stoky.example.org/api/health")
        #expect(transport.requests.first?.httpShouldHandleCookies == false)
    }

    @Test(arguments: [URLError.Code.serverCertificateUntrusted, .serverCertificateHasBadDate,
                      .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid])
    func aCertificateThePhoneDoesNotTrust(_ code: URLError.Code) async {
        #expect(await ServerProbe.probe(testServer, over: ScriptedTransport(failure: URLError(code))) == .untrusted)
    }

    @Test func nothingThere() async {
        let outcome = await ServerProbe.probe(testServer, over: ScriptedTransport(failure: URLError(.cannotConnectToHost)))
        guard case .unreachable = outcome else { Issue.record("\(outcome)"); return }
    }

    @Test(arguments: [
        // A public name is HTTPS, whatever was typed in front of it.
        ("stoky.example.org", "https://stoky.example.org"),
        (" Stoky.Example.org/ ", "https://stoky.example.org"),
        ("http://stoky.example.org", "https://stoky.example.org"),
        ("10.example.com", "https://10.example.com"),
        ("192.168.1.example.com", "https://192.168.1.example.com"),
        ("172.32.0.5", "https://172.32.0.5"),
        ("100.128.0.1", "https://100.128.0.1"),
        // The local network has no certificates.
        ("192.168.1.20:3000", "http://192.168.1.20:3000"),
        ("10.0.0.4", "http://10.0.0.4"),
        ("172.20.0.5", "http://172.20.0.5"),
        ("100.101.102.103:3000", "http://100.101.102.103:3000"),
        ("http://stoky.local", "http://stoky.local"),
        ("localhost:3000", "http://localhost:3000"),
        ("nas", "http://nas"),
        ("[fd12::1]:3000", "http://[fd12::1]:3000"),
        ("[2001:db8::1]", "https://[2001:db8::1]"),
        // Unless it says it has one.
        ("https://192.168.1.20", "https://192.168.1.20"),
        // What is pasted from the browser's bar is an origin and a page.
        ("https://stoky.example.org/login?next=%2F#top", "https://stoky.example.org"),
    ])
    func normalize(_ typed: String, origin: String) {
        #expect(ServerProbe.normalize(typed)?.absoluteString == origin)
    }

    @Test(arguments: ["", "   ", "https://", "ftp://stoky.example.org", "mi servidor"])
    func garbageIsRefused(_ typed: String) {
        #expect(ServerProbe.normalize(typed) == nil)
    }
}
