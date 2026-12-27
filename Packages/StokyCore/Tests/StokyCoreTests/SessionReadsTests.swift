import Foundation
import StokyAPI
import Testing
@testable import StokyCore

@MainActor
struct SessionReadsTests {
    let phone = SignInPhone()

    private func files(_ session: AccountSession) -> [URL] {
        let reads = AccountDirectory.url(for: session.client.server, userId: session.userId, in: phone.root)
            .appending(path: "reads")
        return (try? FileManager.default.contentsOfDirectory(at: reads, includingPropertiesForKeys: nil)) ?? []
    }

    private var asked: Int { phone.server.calls(to: "product.list").count }

    /// Somebody in, with the catalogue seen and kept.
    private func start() async throws -> (Accounts, AccountSession, Loader<ProductListInput, ProductPage>) {
        serve("Leche")
        let accounts = phone.launch()
        await phone.signIn(accounts)
        let session = try #require(accounts.active)
        try await session.refresh()
        let list = productList()
        await list.load(from: session.reads)
        #expect(list.names == ["Leche"])
        #expect(files(session).count == 1)
        return (accounts, session, list)
    }

    private func serve(_ product: String) {
        phone.server.answers["product.list"] = .init(body: FakeServer.Answer.products(product).body)
    }

    private func end(_ session: AccountSession, _ list: Loader<ProductListInput, ProductPage>) async {
        phone.server.answers["product.list"] = .ended
        await list.refresh()
        #expect(session.needsSignIn)
    }

    @Test func whatIsOnScreenIsAskedForAgainOnceAChangeLands() async throws {
        let (_, session, list) = try await start()
        let before = list.trigger(session.reads)
        await list.load(from: session.reads)
        #expect(asked == 1)

        session.tick("pan", undo: false)
        await settle()
        #expect(list.trigger(session.reads) != before)
        await list.load(from: session.reads)
        #expect(asked == 2)
    }

    @Test func aChangeThatDoesNotLandAsksForNothing() async throws {
        let (_, session, list) = try await start()
        let before = list.trigger(session.reads)
        phone.server.answers["shopping.updateItem"] = .offline
        session.tick("pan", undo: false)
        await settle()
        #expect(session.pending == ["pan"])
        #expect(list.trigger(session.reads) == before)
    }

    @Test func theScreenLooksAgainOnComingBackAndWithTheNetwork() async throws {
        let (accounts, session, list) = try await start()
        var last = list.trigger(session.reads)
        accounts.network(isOnline: false)
        #expect(list.trigger(session.reads) == last)
        accounts.network(isOnline: true)
        #expect(list.trigger(session.reads) != last)
        last = list.trigger(session.reads)
        accounts.resume()
        #expect(list.trigger(session.reads) != last)
    }

    @Test func signingOutLeavesNothingNotEvenAnAnswerOnItsWay() async throws {
        let (accounts, session, list) = try await start()
        let gate = Gate()
        phone.server.gate = gate
        async let late: Void = list.refresh()
        await settle()
        #expect(asked == 2)
        try await accounts.signOut(session)
        gate.open()
        await late
        await settle()
        #expect(files(session).isEmpty)
    }

    // MARK: A session that has ended (stoky `SECURITY.md`, "What removes them")

    @Test func anEndedSessionKeepsItsReadsUntilItCanSignIn() async throws {
        let (accounts, session, list) = try await start()
        await end(session, list)
        #expect(files(session).count == 1)

        for health in [ScriptedServer.Answer.offline, .init(body: "<html>")] {
            phone.server.health = health
            await accounts.reachedSignIn(session)
            #expect(files(session).count == 1)
        }
        let again = productList()
        await again.load(from: phone.launch().active!.reads)
        #expect(again.names == ["Leche"])
    }

    @Test func theSignInTakesTheReadsAndLeavesTheChanges() async throws {
        let (accounts, session, list) = try await start()
        phone.server.answers["shopping.updateItem"] = .ended
        session.tick("pan", undo: false)
        await end(session, list)
        await settle()

        await accounts.reachedSignIn(session)
        #expect(files(session).isEmpty)
        #expect(session.pending == ["pan"])
        // Memory too: another screen finds nothing.
        let another = productList()
        await another.load(from: session.reads)
        #expect(another.value == nil)

        // The one that stayed open goes on, and is kept again.
        let last = list.trigger(session.reads)
        serve("Pan")
        phone.server.answers["shopping.updateItem"] = nil
        await phone.signIn(accounts, again: session)
        #expect(list.trigger(session.reads) != last)
        await list.load(from: session.reads)
        #expect(list.names == ["Pan"])
        #expect(files(session).count == 1)
        await settle()
        #expect(session.pending.isEmpty)
    }

    @Test func aSessionThatStandsKeepsItsReads() async throws {
        let (accounts, session, _) = try await start()
        await accounts.reachedSignIn(session)
        #expect(files(session).count == 1)
    }

    @Test(arguments: [true, false])
    func anotherPersonSigningInTakesOnlyWhatAnEndedSessionLeft(hasEnded: Bool) async throws {
        let (accounts, session, list) = try await start()
        if hasEnded { await end(session, list) }
        phone.server.signIn = .signedIn("t2", userId: "u2")
        await phone.signIn(accounts)
        #expect(accounts.active !== session)
        await settle()
        #expect(files(session).isEmpty == hasEnded)
    }
}
