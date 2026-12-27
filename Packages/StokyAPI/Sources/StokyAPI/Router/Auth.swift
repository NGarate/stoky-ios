import Foundation

// `stoky/src/server/trpc/routers/auth.ts` and `validations/auth.ts`,
// `validations/preferences.ts`.

/// `registerSchema`. Creates the household and its owner, and works only while
/// the installation has no account; the person then signs in.
public struct RegisterInput: TRPCInput {
    public var email: String
    public var name: String
    public var password: String
    public var householdName: String

    public init(email: String, name: String, password: String, householdName: String) {
        self.email = email
        self.name = name
        self.password = password
        self.householdName = householdName
    }
}

public struct Registration: Codable, Hashable, Sendable {
    public var user: BearerSignIn.User
}

public enum HouseholdRole: String, Codable, Sendable {
    case owner = "OWNER"
    case admin = "ADMIN"
    case member = "MEMBER"
    case kitchen = "KITCHEN"

    /// `CAPABILITY_ROLES` in `stoky/src/server/trpc/trpc.ts`.
    public var canWrite: Bool { self != .kitchen }
    public var isAdmin: Bool { self == .owner || self == .admin }
}

/// `SNACKBAR_DURATIONS` in `stoky/src/lib/snackbar-duration.ts`.
public enum SnackbarDuration: String, Codable, Sendable {
    case `default`, long, forever

    /// The column is free text, and the web reads a value it does not know as
    /// the default: this preference must not be what keeps `auth.me` from
    /// decoding.
    public init(from decoder: any Decoder) throws {
        self = SnackbarDuration(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .default
    }
}

/// `snackbarDurationSchema`, and what the resolver answers.
public struct SnackbarPreference: TRPCInput, Codable {
    public var snackbarDuration: SnackbarDuration
    public init(snackbarDuration: SnackbarDuration) { self.snackbarDuration = snackbarDuration }
}

/// `auth.me`
public struct Me: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var email: String
    public var name: String
    public var locale: String
    public var snackbarDuration: SnackbarDuration
    public var role: HouseholdRole
    public var household: Household?
    public var twoFactorEnabled: Bool
}

/// `ListedSession` in `stoky/src/lib/auth/session-list.ts`.
public struct DeviceSession: Codable, Hashable, Sendable, Identifiable {
    /// Product names, never translated; `nil` is unknown.
    public struct Device: Codable, Hashable, Sendable {
        public var browser: String?
        public var os: String?
    }

    public enum Screen: String, Codable, Sendable {
        case dashboard = "DASHBOARD"
        case shopping = "SHOPPING"
        case kitchen = "KITCHEN"
    }

    public var id: String
    public var device: Device
    public var screen: Screen?
    public var signedInAt: Date
    public var lastUsedAt: Date
    public var expiresAt: Date
    public var remembered: Bool
    /// The session asking. Absent from `household.memberSessions`.
    public var current: Bool?
}

/// `endSessionsSchema`. `sessionId` is required by `.one` and ignored by the rest.
public struct EndSessionsInput: TRPCInput {
    public enum Scope: String, Encodable, Sendable { case one, others, all }

    public var currentPassword: String
    public var scope: Scope
    public var sessionId: String?

    public init(currentPassword: String, scope: Scope, sessionId: String? = nil) {
        self.currentPassword = currentPassword
        self.scope = scope
        self.sessionId = sessionId
    }
}

public struct EndedSessions: Codable, Hashable, Sendable {
    public var ended: Int
    /// Whether the caller's own went too. Only `auth.endSessions` says.
    public var includedCurrent: Bool?
}

/// `changePasswordSchema`
public struct ChangePasswordInput: TRPCInput {
    public var currentPassword: String
    public var newPassword: String

    public init(currentPassword: String, newPassword: String) {
        self.currentPassword = currentPassword
        self.newPassword = newPassword
    }
}

/// `confirmPasswordSchema` and `endHouseholdSessionsSchema`.
public struct CurrentPasswordInput: TRPCInput {
    public var currentPassword: String
    public init(currentPassword: String) { self.currentPassword = currentPassword }
}

public struct PasswordConfirmation: Codable, Hashable, Sendable {
    public var expiresAt: Date
}
