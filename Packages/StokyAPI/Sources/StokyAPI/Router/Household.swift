// `stoky/src/server/trpc/routers/household.ts` and `validations/household.ts`.

public struct Household: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var tabName: String?
    public var appName: String?
}

/// `household.current`
public struct CurrentHousehold: Codable, Hashable, Sendable {
    public var household: Household?
    public var role: HouseholdRole
}

/// `householdSchema`. An empty `tabName` or `appName` goes back to the default.
public struct UpdateHouseholdInput: TRPCInput {
    public var name: String
    public var tabName: String?
    public var appName: String?

    public init(name: String, tabName: String? = nil, appName: String? = nil) {
        self.name = name
        self.tabName = tabName
        self.appName = appName
    }
}

public struct Member: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var email: String
    public var role: HouseholdRole
    /// Only `household.members` sends it.
    public var twoFactorEnabled: Bool?
}

/// `addMemberSchema`. Only MEMBER and KITCHEN may be created.
public struct AddMemberInput: TRPCInput {
    public var name: String
    public var email: String
    public var password: String
    public var role: HouseholdRole

    public init(name: String, email: String, password: String, role: HouseholdRole) {
        self.name = name
        self.email = email
        self.password = password
        self.role = role
    }
}

/// `updateMemberRoleSchema`
public struct UpdateRoleInput: TRPCInput {
    public var userId: String
    public var role: HouseholdRole

    public init(userId: String, role: HouseholdRole) {
        self.userId = userId
        self.role = role
    }
}

/// `removeMemberSchema` and `memberSessionsSchema`.
public struct UserIDInput: TRPCInput {
    public var userId: String
    public init(userId: String) { self.userId = userId }
}

/// `endMemberSessionsSchema`. Every session when `sessionId` is left out.
public struct EndMemberSessionsInput: TRPCInput {
    public var userId: String
    public var sessionId: String?

    public init(userId: String, sessionId: String? = nil) {
        self.userId = userId
        self.sessionId = sessionId
    }
}

/// `resetMemberPasswordSchema`
public struct ResetMemberPasswordInput: TRPCInput {
    public var userId: String
    public var newPassword: String

    public init(userId: String, newPassword: String) {
        self.userId = userId
        self.newPassword = newPassword
    }
}

/// `removeMemberTwoFactorSchema`. The password is the caller's own.
public struct RemoveMemberTwoFactorInput: TRPCInput {
    public var userId: String
    public var currentPassword: String

    public init(userId: String, currentPassword: String) {
        self.userId = userId
        self.currentPassword = currentPassword
    }
}
