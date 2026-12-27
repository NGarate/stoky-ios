import Foundation
import StokyAPI
import Testing
@testable import StokyCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct SessionRulesTests {
    /// The vectors of `stoky/src/__tests__/unit/landing.test.ts`, and the role
    /// nobody has said yet.
    @Test func whereAPersonLands() {
        for role in [HouseholdRole.owner, .admin, .member] {
            #expect(Landing(choice: nil, role: role) == .ask)
        }
        #expect(Landing(choice: nil, role: .kitchen) == .screen(.kitchen))
        #expect(Landing(choice: .shopping, role: .kitchen) == .screen(.shopping))
        #expect(Landing(choice: .dashboard, role: .member) == .screen(.dashboard))
        #expect(Landing(choice: .kitchen, role: nil) == .screen(.kitchen))
        #expect(Landing(choice: nil, role: nil) == .unknown)
    }

    @Test func whatEachRoleMayDo() {
        let roles: [HouseholdRole?] = [.owner, .admin, .member, .kitchen, nil]
        #expect(roles.map(Tier.household.permission) == [.allowed, .allowed, .allowed, .allowed, .allowed])
        #expect(roles.map(Tier.write.permission) == [.allowed, .allowed, .allowed, .refused, .unknown])
        #expect(roles.map(Tier.admin.permission) == [.allowed, .allowed, .refused, .refused, .unknown])
    }

    // MARK: The connection

    @Test func theConnectionKeepsNothing() {
        let configuration = URLSession.stoky().configuration
        #expect(configuration.httpCookieStorage == nil)
        #expect(configuration.httpCookieAcceptPolicy == .never)
        #expect(!configuration.httpShouldSetCookies)
        #expect(configuration.urlCache == nil)
    }

    @Test(arguments: [
        ("https://stoky.example.org/api/health/", true),
        ("https://STOKY.example.org:443/x", true),
        ("http://stoky.example.org/api/health", false),
        ("https://stoky.example.org:8443/api/health", false),
        ("https://evil.example/api/health", false),
    ])
    func aRedirectStaysWithinTheOrigin(target: String, followed: Bool) async {
        let session = URLSession.stoky()
        let asked = URL(string: "https://stoky.example.org/api/health")!
        let next: URLRequest? = await withCheckedContinuation { continuation in
            SameOriginRedirects().urlSession(
                session, task: session.dataTask(with: asked),
                willPerformHTTPRedirection: HTTPURLResponse(url: asked, statusCode: 307, httpVersion: nil, headerFields: nil)!,
                newRequest: URLRequest(url: URL(string: target)!)) { continuation.resume(returning: $0) }
        }
        #expect((next != nil) == followed)
    }
}
