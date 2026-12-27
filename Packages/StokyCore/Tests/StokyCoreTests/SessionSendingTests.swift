import Foundation
import Testing
import StokyAPI
@testable import StokyCore

/// When queued changes go: every reason to send, and one drain and one timer
/// for all of them. `me` asks for long notices, so an undo lasts 30 seconds.
@MainActor
struct SessionSendingTests {
    private let phone = SignInPhone()
    private var server: ScriptedServer { phone.server }
    private var clock: HandClock { phone.clock }

    @Test func aChangeGoesWhenItsUndoHasGone() async throws {
        let session = try await phone.session()
        session.tick("a")
        await clock.advance(29)
        #expect(server.changes == [])
        #expect(session.pending == ["a"])
        await clock.advance(1)
        #expect(server.changes == ["a"])
        #expect(session.sync.state == .synced)
    }

    @Test func withoutAnUndoItGoesAtOnceAndSaysNothing() async throws {
        let session = try await phone.session()
        session.tick("a", undo: false)
        await settle()
        #expect(server.changes == ["a"])
        #expect(session.notices.visible.isEmpty)
    }

    /// 15 seconds for this person, from `auth.me` and not from the start.
    @Test func confirmationsFollowThePreferenceOfTheAccount() async throws {
        let session = try await phone.session()
        session.notices.done(.web("saved"))
        await clock.advance(14)
        #expect(session.notices.visible.count == 1)
        await clock.advance(1)
        #expect(session.notices.visible.isEmpty)
    }

    /// The undone one was what the others were waiting for.
    @Test func undoingTheFirstLetsTheNextGo() async throws {
        let session = try await phone.session()
        session.tick("a")
        session.tick("b", undo: false)
        await settle()
        #expect(server.changes == [])
        session.notices.undo(try #require(session.notices.visible.first).id)
        await settle()
        #expect(server.changes == ["b"])
        #expect(session.pending == [])
    }

    @Test func anUndoThatCannotBeSaysSo() async throws {
        let session = try await phone.session()
        let id = try #require(session.tick("a"))
        #expect(session.queue.cancel(id))
        session.notices.undo(try #require(session.notices.visible.first).id)
        #expect(session.notices.visible.map(\.phrase) == [.web("snackbar.undoTooLate")])
        #expect(session.notices.visible.first?.isFailure == true)
    }

    /// Its undo, still on screen, would have said that it was too late.
    @Test func takenBackByItsRowItsNoticeGoesToo() async throws {
        let session = try await phone.session()
        let id = try #require(session.tick("a"))
        session.tick("b")
        #expect(session.cancel(id))
        #expect(!session.cancel(id))
        #expect(session.pending == ["b"])
        #expect(session.notices.visible.map(\.phrase) == [.web("offline.tickedOff", ["name": "b"])])
    }

    @Test func oneMadeDuringASendGoesToo() async throws {
        let session = try await phone.session()
        let gate = Gate()
        server.gate = gate
        session.tick("a", undo: false)
        await gate.arrival()
        session.tick("b", undo: false)
        await settle()
        #expect(server.changes == ["a"])
        gate.open()
        await settle()
        #expect(server.changes == ["a", "b"])
    }

    /// Eight strikes and a change is given up: tapping must not spend them.
    @Test func tapsDoNotHurryAServerThatSaidLater() async throws {
        let session = try await phone.session()
        server.answers["shopping.updateItem"] = .refusal(503)
        for name in ["a", "b", "c", "d"] {
            session.tick(name, undo: false)
            await settle()
        }
        #expect(server.changes == ["a"])
        #expect(clock.waits.count == 1)

        server.answers = [:]
        await clock.advance(600)
        #expect(server.changes == ["a", "a", "b", "c", "d"])
    }

    @Test func manyReasonsAtOnceAreOneTimer() async throws {
        let accounts = phone.launch()
        await phone.signIn(accounts)
        let session = try #require(accounts.active)
        try await session.refresh()
        session.tick("a")
        await settle()
        for _ in 0..<5 {
            accounts.resume()
            accounts.network(isOnline: true)
            session.sendNow()
            await settle()
        }
        #expect(server.changes == [])
        // The queue's, and the notice's.
        #expect(clock.waits.count == 2)
        await clock.advance(30)
        #expect(server.changes == ["a"])
        #expect(clock.waits == [])
    }

    @Test func withoutANetworkNothingIsTriedUntilItIsBack() async throws {
        let accounts = phone.launch()
        await phone.signIn(accounts)
        let session = try #require(accounts.active)
        try await session.refresh()
        session.tick("a")
        await settle()
        accounts.network(isOnline: false)
        session.tick("b", undo: false)
        await clock.advance(3600)
        #expect(server.changes == [])
        #expect(clock.waits == [])
        accounts.network(isOnline: true)
        await settle()
        #expect(server.changes == ["a", "b"])
    }

    /// "Enviar ahora" is the answer to a network the device is wrong about.
    @Test func askedForItIsTriedWhateverTheDeviceBelieves() async throws {
        let accounts = phone.launch()
        await phone.signIn(accounts)
        let session = try #require(accounts.active)
        try await session.refresh()
        await settle()
        accounts.network(isOnline: false)
        session.tick("a", undo: false)
        await settle()
        #expect(server.changes == [])
        server.answers["shopping.updateItem"] = .offline
        session.sendNow()
        await settle()
        #expect(server.changes == ["a"])
        // Once: it is not tried again by itself.
        #expect(clock.waits == [])
        server.answers = [:]
        session.sendNow()
        await settle()
        #expect(session.pending == [])
    }

    /// Composed before `auth.me` was ever answered.
    @Test func learningTheHouseholdSendsWhatWaitedForIt() async throws {
        let accounts = phone.launch()
        await phone.signIn(accounts)
        let session = try #require(accounts.active)
        session.tick("a", undo: false)
        await settle()
        #expect(server.changes == [])
        try await session.refresh()
        await settle()
        #expect(server.changes == ["a"])
    }

    @Test func aRelaunchSendsWhatWasLeft() async throws {
        let session = try await phone.session()
        server.answers["shopping.updateItem"] = .offline
        session.tick("a", undo: false)
        await settle()
        server.answers = [:]
        let again = phone.launch()
        #expect(again.active?.pending == ["a"])
        again.resume()
        await settle()
        #expect(again.active?.pending == [])
    }

    // MARK: The session ending

    @Test func a401WhileSendingAsksToSignInAndThenGoesOn() async throws {
        let accounts = phone.launch()
        await phone.signIn(accounts)
        let session = try #require(accounts.active)
        try await session.refresh()
        server.answers["shopping.updateItem"] = .ended
        let id = session.tick("a", undo: false)
        await settle()
        #expect(session.needsSignIn)
        #expect(session.sync == status(.needsSignIn, 1))
        #expect(session.syncPhrase == .web("offline.needsSignin"))
        #expect(clock.waits == [])

        server.answers = [:]
        await phone.signIn(accounts, again: session)
        await settle()
        #expect(session.queue === accounts.active?.queue)
        #expect(session.sync.state == .synced)
        let sent = server.calls(to: "shopping.updateItem").map { request in
            (try? JSONValue.parse(request.httpBody ?? Data()))?["json"]?["idempotencyKey"]?.stringValue
        }
        #expect(sent == [id?.uuidString, id?.uuidString] || sent == [id?.uuidString.lowercased(), id?.uuidString.lowercased()])
    }

    /// A read found out first: the queue has not tried yet.
    @Test func anEndedSessionIsSaidFirstWhoeverFoundOut() async throws {
        let session = try await phone.session()
        server.me = .ended
        try? await session.refresh()
        #expect(session.sync == status(.needsSignIn, 0))
        #expect(session.syncPhrase == .web("security.passkeysSignedOut"))
        session.tick("a")
        #expect(session.syncPhrase == .web("offline.needsSignin"))
    }

    private func status(_ state: SyncState, _ count: Int) -> SyncStatus {
        var status = SyncStatus(of: QueueState())
        status.state = state
        status.count = count
        return status
    }

    // MARK: Leaving the app

    @Test func leavingWaitsOutTheUndosAndSends() async throws {
        let accounts = phone.launch()
        await phone.signIn(accounts)
        let session = try #require(accounts.active)
        try await session.refresh()
        session.tick("a")
        await clock.advance(5)
        session.tick("b")
        var isOver = false
        let leaving = Task {
            await accounts.finishSending()
            isOver = true
        }
        await clock.advance(25)
        #expect(server.changes == ["a"])
        #expect(!isOver)
        await clock.advance(5)
        #expect(server.changes == ["a", "b"])
        #expect(isOver)
        await leaving.value
    }

    /// The seconds iOS gives are not for insisting.
    @Test func leavingDoesNotWaitForAServerThatIsAway() async throws {
        let accounts = phone.launch()
        await phone.signIn(accounts)
        let session = try #require(accounts.active)
        try await session.refresh()
        server.answers["shopping.updateItem"] = .offline
        session.tick("a", undo: false)
        await accounts.finishSending()
        #expect(session.pending == ["a"])
        #expect(clock.waits.count == 1)
    }

    // MARK: Roles

    /// `trpc.ts`: `householdProcedure` for the two, `writeProcedure` for the rest.
    @Test func kitchenIsOfferedOnlyItsTwoQueuedWrites() async throws {
        #expect(Procedures.queueable.keys.filter { Tier(queued: $0) == .household }.sorted()
            == ["inventory.consumeStock", "shopping.addItem"])
        let session = try await phone.session(role: "KITCHEN")
        #expect(!session.mayWrite(Procedures.Shopping.updateItem))
        #expect(session.tick("a") == nil)
        #expect(session.pending == [])
        #expect(session.notices.visible.isEmpty)
        #expect(session.mayWrite(Procedures.Inventory.consumeStock))
        #expect(session.consume("p") != nil)
    }

    @Test func aRoleNotYetKnownMayWrite() async throws {
        let accounts = phone.launch()
        await phone.signIn(accounts)
        #expect(try #require(accounts.active).mayWrite(Procedures.Shopping.updateItem))
    }

    @Test func withNoRoomNothingIsClaimed() async throws {
        let session = try await phone.session()
        for index in 0..<WriteQueue.maxPending { session.tick("\(index)") }
        let shown = session.notices.visible.map(\.id)
        #expect(session.tick("one more") == nil)
        #expect(session.notices.visible.map(\.id) == shown)
        #expect(session.syncPhrase == .web("offline.full"))
    }

    // MARK: Signing out

    @Test func signingOutTakesTheUnsentWithIt() async throws {
        let accounts = phone.launch()
        await phone.signIn(accounts)
        let session = try #require(accounts.active)
        try await session.refresh()
        session.tick("a")
        try await accounts.signOut(session)
        await phone.signIn(accounts)
        #expect(accounts.active?.pending == [])
        await clock.advance(60)
        #expect(server.changes == [])
    }

    @Test func sendingFirstDoesNotLeaveWithSomethingUnsent() async throws {
        let accounts = phone.launch()
        await phone.signIn(accounts)
        let session = try #require(accounts.active)
        try await session.refresh()
        session.tick("a")
        await #expect(throws: Accounts.SignOutError.unsent) { try await accounts.sendAndSignOut(session) }
        #expect(accounts.active === session)
        #expect(session.pending == ["a"])
        #expect(server.calls(to: "sign-out").isEmpty)

        await clock.advance(30)
        session.tick("b", undo: false)
        try await accounts.sendAndSignOut(session)
        #expect(server.changes == ["a", "b"])
        #expect(accounts.active == nil)
    }

    /// Nobody has been told of the refusal yet, and leaving would delete it.
    @Test func sendingFirstStaysWhenOneIsRefusedOnTheWay() async throws {
        let accounts = phone.launch()
        await phone.signIn(accounts)
        let session = try #require(accounts.active)
        try await session.refresh()
        server.answers["inventory.consumeStock"] = .refusal(409)
        session.consume("milk")
        await #expect(throws: Accounts.SignOutError.unsent) { try await accounts.sendAndSignOut(session) }
        #expect(session.failed == ["milk"])
        // Told, and asking again.
        try await accounts.sendAndSignOut(session)
        #expect(accounts.active == nil)
    }

    /// The Keychain failed after the server had been told: the token is dead,
    /// and telling it again would never succeed.
    @Test func aSecondAttemptDoesNotTellTheServerTwice() async throws {
        let accounts = phone.launch()
        await phone.signIn(accounts)
        let session = try #require(accounts.active)
        phone.secrets.isLocked = true
        await #expect(throws: MemorySecrets.Locked.self) { try await accounts.signOut(session) }
        phone.secrets.isLocked = false
        server.signOut = .init(status: 401)
        try await accounts.signOut(session)
        #expect(accounts.active == nil)
    }
}
