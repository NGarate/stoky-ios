import Foundation
import StokyAPI
import Testing
@testable import StokyCore

/// Personas: who is offered what, and how each refusal is worded
/// (`PeopleRoles.test.tsx`, `EndSession.test.tsx`).
@MainActor
struct SettingsPeopleTests {
    private let phone = SignInPhone()

    private func me(_ role: HouseholdRole) throws -> Me {
        var me = try captured(Procedures.Auth.me)
        (me.id, me.role) = ("me", role)
        return me
    }

    @Test func nobodyIsManagedFromTheirOwnRow() throws {
        let own = MemberActions(try member("me", .owner, twoFactor: true), me: try me(.owner))
        #expect(!own.manage && !own.removeTwoFactor)
        // Nor before it is known whose it is.
        let unknown = MemberActions(try member("ana", .member, twoFactor: true), me: nil)
        #expect(!unknown.manage && !unknown.removeTwoFactor)
    }

    @Test(arguments: [
        (HouseholdRole.owner, HouseholdRole.owner, true), (.owner, .member, true),
        (.admin, .owner, false), (.admin, .admin, true), (.admin, .kitchen, true),
    ])
    func anOwnersTwoStepIsAnOwnersToRemove(mine: HouseholdRole, theirs: HouseholdRole, offered: Bool) throws {
        let actions = MemberActions(try member("ana", theirs, twoFactor: true), me: try me(mine))
        #expect(actions.manage)
        #expect(actions.removeTwoFactor == offered)
        #expect(!MemberActions(try member("ana", theirs), me: try me(mine)).removeTwoFactor)
    }

    @Test func onlyAnOwnerEndsTheHouseholds() throws {
        #expect(MemberActions.mayEndHousehold(try me(.owner)))
        #expect(!MemberActions.mayEndHousehold(try me(.admin)))
        #expect(!MemberActions.mayEndHousehold(nil))
    }

    @Test func anOwnersSessionsAreAnOwnersToSee() throws {
        let owner = try member("ana", .owner)
        #expect(MemberActions.unreadableSessions(owner, me: try me(.admin)) == .web("household.revokeFailedNotOwner"))
        #expect(MemberActions.unreadableSessions(owner, me: try me(.owner)) == .web("household.memberSessionsLoadFailed"))
        #expect(MemberActions.unreadableSessions(try member("ana", .member), me: try me(.admin))
            == .web("household.memberSessionsLoadFailed"))
    }

    @Test func aNewMemberIsForTheKitchenUnlessChosen() async throws {
        var new = NewMember()
        #expect(new.role == .kitchen)
        (new.name, new.email, new.password) = (" Ana ", " ana@example.com ", "once letras")
        #expect(!new.canSend)
        new.password = "doce  letras"
        #expect(new.canSend)
        new.email = " "
        #expect(!new.canSend)
        new.email = " ana@example.com "

        let session = try await phone.session(role: "ADMIN")
        phone.server.answers["household.addMember"] = try .contract("household.addMember")
        #expect(await session.add(new) == nil)
        #expect(phone.server.sent("household.addMember")
            == ["name": "Ana", "email": "ana@example.com", "password": "doce  letras", "role": "KITCHEN"])
    }

    @Test(arguments: [
        (409, "CONFLICT", "no", "addEmailTaken"), (429, "TOO_MANY_REQUESTS", "no", "addTooMany"),
        (400, "BAD_REQUEST", "[{ That password contains the person's own name or email address }]", "addPasswordIdentity"),
        (400, "BAD_REQUEST", "[{ That password is too easy to guess }]", "addPasswordTooEasy"),
        // Another field's.
        (400, "BAD_REQUEST", "Invalid email", "addFailed"), (500, "INTERNAL_SERVER_ERROR", "no", "addFailed"),
    ])
    func whyAnAccountWasNotCreated(status: Int, code: String, message: String, key: String) async throws {
        let session = try await phone.session(role: "ADMIN")
        phone.server.answers["household.addMember"] = .no(status, code, message)
        #expect(await session.add(NewMember()) == .web("household.\(key)"))
    }

    @Test func theLastOwnerAndAnOwnersOwn() async throws {
        let session = try await phone.session(role: "ADMIN")
        let ana = try member("ana", .owner)
        for (status, code, end) in [(409, "CONFLICT", "LastOwner"), (403, "FORBIDDEN", "NotOwner"), (500, "X", "")] {
            phone.server.answers = ["household.updateRole": .no(status, code), "household.removeMember": .no(status, code)]
            #expect(await session.setRole(of: ana, to: .member) == .web("household.roleFailed\(end)"))
            #expect(await session.remove(ana) == .web("household.removeFailed\(end)"))
        }
    }

    /// Someone who stops being an owner must not go on being offered what an
    /// owner is.
    @Test func changingOnesOwnRoleAsksWhoOneIs() async throws {
        let session = try await phone.session(role: "OWNER")
        phone.server.answers["household.updateRole"] = try .contract("household.updateRole")
        phone.server.me = .me(role: "ADMIN")
        #expect(await session.setRole(of: try member("ana", .member), to: .admin) == nil)
        #expect(session.me?.role == .owner)
        #expect(await session.setRole(of: try member("u1", .owner), to: .admin) == nil)
        #expect(session.me?.role == .admin)
        #expect(phone.server.sent("household.updateRole") == ["userId": "u1", "role": "ADMIN"])
    }

    @Test func aNewPasswordForAMember() async throws {
        let session = try await phone.session(role: "ADMIN")
        let ana = try member("ana", .member)
        #expect(await session.setPassword(of: ana, to: "once letras") == .web("household.resetTooShort", ["min": 12]))
        #expect(phone.server.calls(to: "resetMemberPassword").isEmpty)
        for (status, code, message, key) in [
            (429, "TOO_MANY_REQUESTS", "no", "resetTooMany"), (403, "FORBIDDEN", "no", "resetFailedNotOwner"),
            (400, "BAD_REQUEST", "That password contains the person's own name or email address", "addPasswordIdentity"),
            (400, "BAD_REQUEST", "no", "resetTooEasy"), (404, "NOT_FOUND", "no", "resetFailed"),
        ] {
            phone.server.answers["household.resetMemberPassword"] = .no(status, code, message)
            #expect(await session.setPassword(of: ana, to: "doce  letras") == .web("household.\(key)"))
        }
        phone.server.answers = [:]
        #expect(await session.setPassword(of: ana, to: "doce  letras") == nil)
        #expect(phone.server.sent("household.resetMemberPassword") == ["userId": "ana", "newPassword": "doce  letras"])
    }

    @Test func oneOfTheirSessionsOrAllOfThem() async throws {
        let session = try await phone.session(role: "ADMIN")
        let ana = try member("ana", .member)
        phone.server.answers["household.endMemberSessions"] = try .contract("household.endMemberSessions")
        #expect(await session.endSessions(of: ana, one: try device("s1", current: nil)) == nil)
        #expect(phone.server.sent("household.endMemberSessions") == ["userId": "ana", "sessionId": "s1"])
        #expect(await session.endSessions(of: ana) == nil)
        #expect(phone.server.sent("household.endMemberSessions") == ["userId": "ana"])

        phone.server.answers["household.endMemberSessions"] = .no(403, "FORBIDDEN")
        #expect(await session.endSessions(of: ana) == .web("household.revokeFailedNotOwner"))
        // It had already ended: the list is asked for again.
        let mark = session.reads.mark
        phone.server.answers["household.endMemberSessions"] = .no(404, "NOT_FOUND")
        #expect(await session.endSessions(of: ana) == .web("household.memberSessionsGone"))
        #expect(session.reads.mark == mark + 1)
    }

    @Test func takingATwoStepOff() async throws {
        let session = try await phone.session(role: "ADMIN")
        let ana = try member("ana", .member, twoFactor: true)
        for (answer, phrase) in [
            (ScriptedServer.Answer.wrongPassword, Phrase.web("reauth.wrong")),
            (.no(403, "FORBIDDEN"), .web("household.removeTwoFactorNotOwner")),
            (.no(409, "CONFLICT"), .web("household.removeTwoFactorChanged")),
        ] {
            phone.server.answers["household.removeMemberTwoFactor"] = answer
            #expect(await session.removeTwoFactor(of: ana, password: "secret") == phrase)
        }
        #expect(phone.server.sent("household.removeMemberTwoFactor") == ["userId": "ana", "currentPassword": "secret"])
    }
}
