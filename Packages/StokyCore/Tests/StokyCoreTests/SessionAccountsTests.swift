import Foundation
import StokyAPI
import Testing
@testable import StokyCore

@MainActor
struct SessionAccountsTests {
    let phone = SignInPhone()

    @Test func aFreshInstallHasNobody() {
        let accounts = phone.launch()
        #expect(accounts.state == .ready)
        #expect(accounts.active == nil)
    }

    @Test func aRelaunchFindsTheAccountAndItsToken() async throws {
        let first = phone.launch()
        await phone.signIn(first)
        try await first.active?.refresh()

        let active = try #require(phone.launch().active)
        #expect(active.id == "https://stoky.example.org u1")
        #expect(active.me?.household?.name == "Casa")
        #expect(active.me?.snackbarDuration == .long)
        #expect(!active.needsSignIn)
        try await active.refresh()
        #expect(phone.server.requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer t1")
    }

    /// Keychain items outlive the app; what says it was installed does not.
    @Test func whatADeletedAppLeftIsRemoved() async {
        await phone.signIn(phone.launch())
        #expect(!phone.secrets.items.isEmpty)
        phone.defaults.removeObject(forKey: "installed")
        #expect(phone.launch().active == nil)
        #expect(phone.secrets.items.isEmpty)
    }

    @Test func lockedIsNotEmpty() async {
        await phone.signIn(phone.launch())
        phone.secrets.isLocked = true
        let accounts = phone.launch()
        #expect(accounts.state == .unreadable)

        phone.secrets.isLocked = false
        accounts.load()
        #expect(accounts.state == .ready)
        #expect(accounts.active != nil)
    }

    /// Locked on the very first launch: not yet cleaned, so not yet installed.
    @Test func lockedOnTheFirstLaunchStillCleansLater() async {
        await phone.signIn(phone.launch())
        phone.defaults.removeObject(forKey: "installed")
        phone.secrets.isLocked = true
        let accounts = phone.launch()
        #expect(accounts.state == .unreadable)
        phone.secrets.isLocked = false
        accounts.load()
        #expect(accounts.active == nil)
    }

    /// `me` as another version wrote it: the token beside it still counts.
    @Test func anUnreadableMeDoesNotCostTheSession() async throws {
        await phone.signIn(phone.launch())
        let key = "https://stoky.example.org u1"
        var item = try JSONValue.parse(try #require(phone.secrets.items[key]))
        guard case .object(var members) = item else { return #expect(Bool(false)) }
        members["me"] = ["id": 3]
        item = .object(members)
        phone.secrets.items[key] = try item.serialized()
        let active = try #require(phone.launch().active)
        #expect(active.me == nil)
        #expect(active.name == "Noel")
    }

    // MARK: Signing in again

    @Test func a401AsksForThePasswordAndDiscardsNothing() async throws {
        let accounts = phone.launch()
        await phone.signIn(accounts)
        let session = try #require(accounts.active)
        try await session.refresh()

        phone.server.me = .ended
        await #expect(throws: (any Error).self) { try await session.refresh() }
        #expect(session.needsSignIn)
        #expect(session.me?.role == .member)
        #expect(phone.secrets.items.count == 2)
    }

    @Test(arguments: [
        TRPCClientError.server(TRPCError(code: "FORBIDDEN", httpStatus: 403, message: "")) as any Error & Sendable,
        TRPCClientError.notTRPC(status: 401, body: "<html>"),
        URLError(.notConnectedToInternet),
    ])
    func onlyStokys401EndsASession(error: any Error & Sendable) async throws {
        let accounts = phone.launch()
        await phone.signIn(accounts)
        let session = try #require(accounts.active)
        session.report(error)
        #expect(!session.needsSignIn)
    }

    /// The same object goes on, with the new token: open screens and unsent
    /// changes hang from it.
    @Test func theSamePersonAgainIsTheSameAccount() async throws {
        let accounts = phone.launch()
        await phone.signIn(accounts)
        let session = try #require(accounts.active)
        try await session.refresh()
        phone.server.me = .ended
        try? await session.refresh()

        phone.server.me = .me(role: "MEMBER")
        phone.server.signIn = .signedIn("t2")
        let flow = await phone.signIn(accounts, again: session)
        #expect(flow.refusal == nil)
        #expect(accounts.sessions.count == 1)
        #expect(accounts.active === session)
        #expect(!session.needsSignIn)
        #expect(session.me != nil)
        try await session.refresh()
        #expect(phone.server.requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer t2")
        try await phone.launch().active?.refresh()
        #expect(phone.server.requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer t2")
    }

    @Test func anotherPersonOrServerIsAnotherAccount() async throws {
        let accounts = phone.launch()
        await phone.signIn(accounts)
        let mine = try #require(accounts.active)
        phone.server.signIn = .signedIn("t2", userId: "u2")
        await phone.signIn(accounts)
        await phone.signIn(accounts, at: "http://192.168.1.5:3000")
        #expect(accounts.sessions.map(\.id) == [
            "https://stoky.example.org u1", "https://stoky.example.org u2", "http://192.168.1.5:3000 u2",
        ])
        #expect(accounts.active?.id == "http://192.168.1.5:3000 u2")
        #expect(accounts.sessions.map(\.serverName) == ["stoky.example.org", "stoky.example.org", "192.168.1.5:3000"])
        // One each, and one for the sign-ins.
        #expect(phone.transports == 4)

        accounts.open(mine)
        #expect(phone.launch().active?.id == mine.id)
    }

    // MARK: Signing out

    @Test func signingOutTellsTheServerAndForgets() async throws {
        let accounts = phone.launch()
        await phone.signIn(accounts)
        let session = try #require(accounts.active)
        session.landingChoice = .shopping
        try await accounts.signOut(session)
        #expect(phone.server.calls(to: "sign-out").first?.value(forHTTPHeaderField: "Authorization") == "Bearer t1")
        #expect(accounts.active == nil)
        #expect(phone.secrets.items.isEmpty)
        #expect(phone.launch().sessions.isEmpty)

        // Asked once per person and device, as on the web.
        await phone.signIn(accounts)
        #expect(accounts.active?.landingChoice == .shopping)
    }

    @Test(arguments: [ScriptedServer.Answer.offline, .init(status: 502, body: "<html>")])
    func aServerThatCannotBeToldIsThePersonsDecision(answer: ScriptedServer.Answer) async throws {
        let accounts = phone.launch()
        await phone.signIn(accounts)
        let session = try #require(accounts.active)
        phone.server.signOut = answer
        await #expect(throws: Accounts.SignOutError.serverNotTold) { try await accounts.signOut(session) }
        #expect(accounts.active === session)
        #expect(phone.launch().active != nil)

        try await accounts.signOut(session, tellingServer: false)
        #expect(accounts.active == nil)
        #expect(phone.launch().active == nil)
    }

    @Test func aSessionThatHasEndedNeedsNoTelling() async throws {
        let accounts = phone.launch()
        await phone.signIn(accounts)
        let session = try #require(accounts.active)
        phone.server.me = .ended
        try? await session.refresh()
        try await accounts.signOut(session)
        #expect(phone.server.calls(to: "sign-out").isEmpty)
        #expect(accounts.active == nil)
    }

    @Test func signingOutOfOneOpensAnother() async throws {
        let accounts = phone.launch()
        await phone.signIn(accounts)
        phone.server.signIn = .signedIn("t2", userId: "u2")
        await phone.signIn(accounts)
        try await accounts.signOut(try #require(accounts.active))
        #expect(accounts.active?.userId == "u1")
        #expect(phone.launch().active?.userId == "u1")
    }

    @Test func aLateAnswerDoesNotBringTheTokenBack() async throws {
        let accounts = phone.launch()
        await phone.signIn(accounts)
        let session = try #require(accounts.active)
        try await accounts.signOut(session)
        try await session.refresh()
        #expect(phone.secrets.items[session.id] == nil)
    }
}
