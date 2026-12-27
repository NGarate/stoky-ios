import Foundation
import StokyAPI
import Testing
@testable import StokyCore

/// Seguridad y acceso (`DeviceList.test.tsx`, `EndSession.test.tsx`).
@MainActor
struct SettingsSecurityTests {
    private let phone = SignInPhone()
    private var server: ScriptedServer { phone.server }

    private func open() async throws -> (Accounts, AccountSession) {
        let accounts = phone.launch()
        await phone.signIn(accounts)
        let session = try #require(accounts.active)
        try await session.refresh()
        return (accounts, session)
    }

    // MARK: A session's words

    @Test func aScreenNamesTheDeviceAndTheBrowserIsADetail() throws {
        let phone = try device("a")
        #expect(phone.name(bare) == "security.deviceOn Stoky iOS")
        #expect(phone.details(expiry: true, bare).map(\.label)
            == ["security.metaLastUsed", "security.metaSignedIn", "security.metaExpires", "security.metaKind"])

        let tablet = try device("b", screen: .kitchen)
        #expect(tablet.name(bare) == "security.screenKITCHEN")
        let details = tablet.details(expiry: false, bare)
        #expect(details.map(\.label)
            == ["security.metaDevice", "security.metaLastUsed", "security.metaSignedIn", "security.metaKind"])
        #expect(details.first?.value == "security.deviceOn Stoky iOS")
        #expect(details.last?.value == "security.kindRemembered")
    }

    @Test func whatIsNotKnownOfADeviceIsNotInvented() throws {
        var session = try device("a")
        session.device.os = nil
        #expect(session.name(bare) == "Stoky")
        session.device.browser = nil
        #expect(session.name(bare) == "security.deviceUnknown")
    }

    // MARK: Before the password

    @Test func onlyWhatEndsThisDeviceSpeaksOfItsChanges() throws {
        let here = SessionEnding.one(try device("a", current: true)), there = SessionEnding.one(try device("b"))
        for ending in [here, .all, .household] {
            #expect(ending.includesThisDevice)
            #expect(ending.actions(pending: 1, unsaved: 0).map(\.label.key) == ["security.endSendFirst", "security.endDiscard"])
            #expect(ending.actions(pending: 1, unsaved: 0).map(\.sendsFirst) == [true, false])
            #expect(ending.losses(pending: 2, unsaved: 1).map(\.key) == ["security.endPending", "session.endSessionUnsaved"])
        }
        for ending in [there, .others] {
            #expect(!ending.includesThisDevice)
            #expect(ending.actions(pending: 1, unsaved: 1).count == 1)
            #expect(ending.losses(pending: 1, unsaved: 1).isEmpty)
        }
    }

    /// Red where something goes that does not come back.
    @Test func theButtonSaysWhatItDoes() throws {
        let here = SessionEnding.one(try device("a", current: true)), there = SessionEnding.one(try device("b"))
        func button(_ ending: SessionEnding, unsaved: Int = 0) -> String {
            let action = ending.actions(pending: 0, unsaved: unsaved)[0]
            return action.label.key + (action.isDestructive ? " red" : "")
        }
        #expect(button(here) == "security.endOne")
        #expect(button(here, unsaved: 1) == "security.endOne red")
        #expect(button(there) == "security.endOne red")
        #expect(button(.others) == "security.endOthers red")
        #expect(button(.all) == "security.endAll")
        #expect(button(.all, unsaved: 1) == "security.endAll red")
        #expect(button(.household) == "household.endAllHouseholdButton red")
        #expect(here.title(device: "x").key == "security.endCurrentTitle")
        #expect(there.title(device: "x") == .web("security.endOneTitle", ["device": "x"]))
    }

    // MARK: Ending others

    @Test func anotherDeviceIsEndedAndThisOneStays() async throws {
        let (accounts, session) = try await open()
        server.answers["auth.endSessions"] = .init(body: #"{"result":{"data":{"json":{"ended":3,"includedCurrent":false}}}}"#)
        session.tick("a", undo: true)
        let one = await session.end(.one(try device("s2")), password: "secret", device: "Tablet", known: 1)
        #expect(one == (true, .web("security.endedOne", ["device": "Tablet"])))
        #expect(server.sent("auth.endSessions") == ["currentPassword": "secret", "scope": "one", "sessionId": "s2"])
        let others = await session.end(.others, password: "secret", device: "", known: 1)
        #expect(others == (true, .web("security.endedOthers", ["count": 3])))
        #expect(server.sent("auth.endSessions") == ["currentPassword": "secret", "scope": "others"])
        #expect(accounts.active?.id == session.id)
        #expect(session.pending == ["a"])
    }

    /// Zero would say that there were none.
    @Test func anAnswerThatCannotBeReadCountsWhatWasListed() async throws {
        let (_, session) = try await open()
        server.answers["auth.endSessions"] = .init(body: #"{"result":{"data":{"json":7}}}"#)
        let others = await session.end(.others, password: "secret", device: "", known: 2)
        #expect(others == (true, .web("security.endedOthers", ["count": 2])))
    }

    @Test func refusalsOfThePassword() async throws {
        let (_, session) = try await open()
        let one = SessionEnding.one(try device("s2"))
        for (answer, phrase) in [
            (ScriptedServer.Answer.wrongPassword, Phrase.web("reauth.wrong")),
            (.no(400, "BAD_REQUEST"), .web("reauth.failed")), (.no(429, "TOO_MANY_REQUESTS"), .web("reauth.tooMany")),
            (.no(404, "NOT_FOUND"), .web("security.endGone")), (.offline, .writeNotSent),
        ] {
            server.answers["auth.endSessions"] = answer
            #expect(await session.end(one, password: "x", device: "", known: 0) == (false, phrase))
        }
    }

    // MARK: Ending this one

    @Test func thisDeviceLeavesOnceTheServerHasEndedIt() async throws {
        let (accounts, session) = try await open()
        server.answers["auth.endSessions"] = try .contract("auth.endSessions")
        session.tick("a")
        #expect(await accounts.leave(session, by: .all, password: "secret", sendingFirst: false) == nil)
        #expect(server.sent("auth.endSessions") == ["currentPassword": "secret", "scope": "all"])
        #expect(accounts.active == nil)
        #expect(phone.secrets.items.isEmpty)
        // Its token is dead: there is nobody to tell.
        #expect(server.calls(to: "sign-out").isEmpty)
    }

    @Test(arguments: [ScriptedServer.Answer.wrongPassword, .offline, .lost])
    func aRefusalDiscardsNothing(answer: ScriptedServer.Answer) async throws {
        let (accounts, session) = try await open()
        server.answers["household.endHouseholdSessions"] = answer
        session.tick("a")
        #expect(await accounts.leave(session, by: .household, password: "x", sendingFirst: false) != nil)
        #expect(accounts.active?.id == session.id)
        #expect(session.pending == ["a"])
        #expect(!session.needsSignIn)
    }

    @Test func anOwnersActIsAnOwners() async throws {
        let (accounts, session) = try await open()
        server.answers["household.endHouseholdSessions"] = .no(403, "FORBIDDEN")
        #expect(await accounts.leave(session, by: .household, password: "x", sendingFirst: false)
            == .web("household.endAllHouseholdNotOwner"))
    }

    @Test func sendingFirstEndsNothingUntilAllIsSent() async throws {
        let (accounts, session) = try await open()
        server.answers["shopping.updateItem"] = .offline
        session.tick("a", undo: false)
        await settle()
        #expect(await accounts.leave(session, by: .all, password: "x", sendingFirst: true) == .web("security.endFailedUnsent"))
        #expect(server.calls(to: "endSessions").isEmpty)
        #expect(session.pending == ["a"])

        server.answers = ["auth.endSessions": try .contract("auth.endSessions")]
        #expect(await accounts.leave(session, by: .all, password: "x", sendingFirst: true) == nil)
        #expect(server.changes.last == "a")
        #expect(accounts.active == nil)
    }

    /// Refused on the way, it would go without the person having been told.
    @Test func sendingFirstStopsAtARefusal() async throws {
        let (accounts, session) = try await open()
        server.answers["shopping.updateItem"] = .offline
        session.tick("a", undo: false)
        await settle()
        server.answers["shopping.updateItem"] = .no(404, "NOT_FOUND")
        #expect(await accounts.leave(session, by: .all, password: "x", sendingFirst: true) == .web("security.endFailedUnsent"))
        #expect(session.failed == ["a"])
        #expect(server.calls(to: "endSessions").isEmpty)
        // Now they have.
        server.answers["auth.endSessions"] = try .contract("auth.endSessions")
        #expect(await accounts.leave(session, by: .all, password: "x", sendingFirst: true) == nil)
    }

    // MARK: The password

    @Test func everythingWrongWithTheFormIsSaidAtOnce() {
        var form = PasswordChange()
        form.new = "once letras"
        #expect(form.problems.map(\.key) == ["password.missingCurrent", "password.newPasswordTooShort", "password.mismatch"])
        (form.current, form.new, form.again) = ("secret", "doce  letras", "doce  letras")
        #expect(form.problems.isEmpty)
    }

    /// The server ends a bearer session with the rest. The person is the same:
    /// what they had not sent waits for them.
    @Test func aNewPasswordAsksToSignInAgainAndKeepsTheQueue() async throws {
        let (accounts, session) = try await open()
        server.answers["auth.changePassword"] = try .contract("auth.changePassword")
        session.tick("a")
        var form = PasswordChange()
        (form.current, form.new) = ("secret", "doce  letras")
        #expect(await session.changePassword(form) == nil)
        #expect(server.sent("auth.changePassword") == ["currentPassword": "secret", "newPassword": "doce  letras"])
        #expect(session.needsSignIn)
        #expect(session.pending == ["a"])

        server.signIn = .signedIn("t2")
        await phone.signIn(accounts, again: session)
        #expect(!session.needsSignIn)
        #expect(session.pending == ["a"])
    }

    @Test func whyAPasswordWasNotChanged() async throws {
        let (_, session) = try await open()
        for (answer, key) in [
            (ScriptedServer.Answer.wrongPassword, "wrongCurrent"), (.no(429, "TOO_MANY_REQUESTS"), "tooMany"),
            (.no(400, "BAD_REQUEST", "That password contains the person's own name or email address"), "identity"),
            (.no(400, "BAD_REQUEST", "[{ too_small }]"), "tooEasy"), (.no(500, "INTERNAL_SERVER_ERROR"), "failed"),
        ] {
            server.answers["auth.changePassword"] = answer
            #expect(await session.changePassword(PasswordChange()) == .web("password.\(key)"))
        }
        #expect(!session.needsSignIn)
    }
}
