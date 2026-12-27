import Foundation
import StokyAPI

/// `src/lib/validations/password.ts`.
public enum PasswordRule {
    public static let shortest = 12
    static let longest = 128

    public static func isLongEnough(_ password: String) -> Bool { password.utf16.count >= shortest }

    // The server's sentences are its way of saying which rule it was.
    static func isIdentity(_ no: TRPCError) -> Bool { no.message.contains("contains the person's own name or email address") }
    static func isTooEasy(_ no: TRPCError) -> Bool { no.message.contains("That password is too easy to guess") }
    static func isWrongCurrent(_ no: TRPCError) -> Bool { no.message.contains("The current password is not correct") }
}

/// What a member's row offers (`src/app/(dashboard)/settings/people/page.tsx`).
/// Changing the role is on every row; these are never on the person's own,
/// which the server refuses, nor before it is known whose row is whose.
public struct MemberActions: Equatable, Sendable {
    /// A new password, their sessions, and out of the household.
    public let manage: Bool
    /// Only where there is one to remove, and an owner's only to an owner.
    public let removeTwoFactor: Bool

    public init(_ member: Member, me: Me?) {
        manage = me.map { $0.id != member.id } ?? false
        removeTwoFactor = manage && member.twoFactorEnabled == true && (member.role != .owner || me?.role == .owner)
    }

    /// Absent for an admin: nothing they can do here would enable it.
    public static func mayEndHousehold(_ me: Me?) -> Bool { me?.role == .owner }

    /// Why a member's sessions could not be read: an owner's are an owner's to
    /// see, and trying again would not help.
    public static func unreadableSessions(_ member: Member, me: Me?) -> Phrase {
        .web(member.role == .owner && me?.role != .owner ? "household.revokeFailedNotOwner" : "household.memberSessionsLoadFailed")
    }
}

/// "Crear una cuenta".
public struct NewMember: Equatable, Sendable {
    public var name = ""
    public var email = ""
    public var password = ""
    /// MEMBER or KITCHEN: the server takes no other.
    public var role = HouseholdRole.kitchen

    public init() {}

    public var canSend: Bool {
        SettingsName.isValid(name) && !email.trimmingCharacters(in: .whitespaces).isEmpty
            && PasswordRule.isLongEnough(password) && password.utf16.count <= PasswordRule.longest
    }

    var input: AddMemberInput {
        AddMemberInput(name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                       email: email.trimmingCharacters(in: .whitespacesAndNewlines), password: password, role: role)
    }

    /// `add-member-refusal.ts`: each named one is where trying again would fail
    /// the same way.
    static func refusal(_ no: TRPCError) -> Phrase {
        if no.code == "CONFLICT" { return .web("household.addEmailTaken") }
        if no.code == "TOO_MANY_REQUESTS" { return .web("household.addTooMany") }
        if PasswordRule.isIdentity(no) { return .web("household.addPasswordIdentity") }
        if PasswordRule.isTooEasy(no) { return .web("household.addPasswordTooEasy") }
        return .web("household.addFailed")
    }
}

/// The server's no to an act on somebody else, in words the admin can act on.
enum MemberRefusal {
    static func role(_ no: TRPCError) -> Phrase {
        switch no.code {
        case "CONFLICT": .web("household.roleFailedLastOwner")
        case "FORBIDDEN": .web("household.roleFailedNotOwner")
        default: .web("household.roleFailed")
        }
    }

    static func removal(_ no: TRPCError) -> Phrase {
        switch no.code {
        case "CONFLICT": .web("household.removeFailedLastOwner")
        case "FORBIDDEN": .web("household.removeFailedNotOwner")
        default: .web("household.removeFailed")
        }
    }

    /// `ResetMemberPasswordDialog.tsx`.
    static func reset(_ no: TRPCError) -> Phrase {
        switch no.code {
        case "TOO_MANY_REQUESTS": .web("household.resetTooMany")
        case "FORBIDDEN": .web("household.resetFailedNotOwner")
        case "BAD_REQUEST": .web(PasswordRule.isIdentity(no) ? "household.addPasswordIdentity" : "household.resetTooEasy")
        default: .web("household.resetFailed")
        }
    }

    /// `MemberSessionsDialog.tsx`.
    static func sessions(_ no: TRPCError) -> Phrase {
        switch no.code {
        case "FORBIDDEN": .web("household.revokeFailedNotOwner")
        case "NOT_FOUND": .web("household.memberSessionsGone")
        default: .web("household.revokeFailed")
        }
    }

    /// `RemoveMemberTwoFactorDialog.tsx`.
    static func twoFactor(_ no: TRPCError) -> Phrase {
        switch no.code {
        case "FORBIDDEN": .web("household.removeTwoFactorNotOwner")
        case "CONFLICT": .web("household.removeTwoFactorChanged")
        default: SessionEnding.passwordRefusal(no)
        }
    }
}

/// What the buttons of Personas do.
extension AccountSession {
    public func add(_ member: NewMember) async -> Phrase? {
        await settle(refused: NewMember.refusal) { _ = try await client.call(Procedures.Household.addMember, member.input) }
    }

    public func setRole(of member: Member, to role: HouseholdRole) async -> Phrase? {
        let failure = await settle(refused: MemberRefusal.role) {
            _ = try await client.call(Procedures.Household.updateRole, UpdateRoleInput(userId: member.id, role: role))
        }
        // Their own: every screen's gates follow it.
        if failure == nil, member.id == userId { try? await refresh() }
        return failure
    }

    public func remove(_ member: Member) async -> Phrase? {
        await settle(refused: MemberRefusal.removal) {
            _ = try await client.call(Procedures.Household.removeMember, UserIDInput(userId: member.id))
        }
    }

    public func setPassword(of member: Member, to password: String) async -> Phrase? {
        guard PasswordRule.isLongEnough(password) else {
            return .web("household.resetTooShort", ["min": .number(Double(PasswordRule.shortest))])
        }
        return await settle(refused: MemberRefusal.reset) {
            _ = try await client.call(Procedures.Household.resetMemberPassword,
                                      ResetMemberPasswordInput(userId: member.id, newPassword: password))
        }
    }

    /// - Parameter one: every one they have when it is nil.
    public func endSessions(of member: Member, one: DeviceSession? = nil) async -> Phrase? {
        await settle(refused: MemberRefusal.sessions) {
            _ = try await client.call(Procedures.Household.endMemberSessions,
                                      EndMemberSessionsInput(userId: member.id, sessionId: one?.id))
        }
    }

    /// - Parameter password: of the person asking, not the member's.
    public func removeTwoFactor(of member: Member, password: String) async -> Phrase? {
        await settle(refused: MemberRefusal.twoFactor) {
            _ = try await client.call(Procedures.Household.removeMemberTwoFactor,
                                      RemoveMemberTwoFactorInput(userId: member.id, currentPassword: password))
        }
    }
}
