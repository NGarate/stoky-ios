import Foundation
import StokyAPI

/// A session as a row (`src/components/session/session-name.ts`,
/// `DeviceList.tsx`).
extension DeviceSession {
    /// The screen it opens on, which tells the kitchen's tablet from a phone of
    /// the same make; else what it runs.
    public func name(_ text: Quantity.Translate) -> String {
        screen.map { text("security.screen\($0.rawValue)", [:]) } ?? deviceName(text)
    }

    private func deviceName(_ text: Quantity.Translate) -> String {
        if let browser = device.browser, let os = device.os { return text("security.deviceOn", ["browser": browser, "os": os]) }
        return device.browser ?? device.os ?? text("security.deviceUnknown", [:])
    }

    /// - Parameter expiry: the person's own list says when each closes; the
    ///   admin's view of a member's does not.
    public func details(expiry: Bool, _ text: Quantity.Translate) -> [(label: String, value: String)] {
        var details: [(String, String)] = []
        if screen != nil { details.append(("security.metaDevice", deviceName(text))) }
        details.append(("security.metaLastUsed", Dates.moment(lastUsedAt)))
        details.append(("security.metaSignedIn", Dates.moment(signedInAt)))
        if expiry { details.append(("security.metaExpires", Dates.moment(expiresAt))) }
        details.append(("security.metaKind", text(remembered ? "security.kindRemembered" : "security.kindBrowser", [:])))
        return details.map { (label: text($0.0, [:]), value: $0.1) }
    }
}

/// One way to go ahead once the password is given again, as a button.
public struct ReauthAction: Equatable, Identifiable, Sendable {
    public let label: Phrase
    public let isDestructive: Bool
    /// Sends what waits before ending this device's session.
    public var sendsFirst = false
    public var id: String { label.key }

    public static let removeTwoFactor = ReauthAction(label: .web("household.removeTwoFactorAction"), isDestructive: true)
}

/// What is about to be ended, once the password is given again.
public enum SessionEnding: Identifiable, Sendable {
    case one(DeviceSession)
    case others
    case all
    /// Everybody's (`EndHouseholdSessions.tsx`).
    case household

    public var id: String {
        switch self {
        case .one(let session): session.id
        case .others: "others"
        case .all: "all"
        case .household: "household"
        }
    }

    /// Whether this device's session is among them, so that it leaves too.
    public var includesThisDevice: Bool {
        switch self {
        case .one(let session): session.current == true
        case .others: false
        case .all, .household: true
        }
    }

    /// - Parameter device: the name of the one session.
    public func title(device: String) -> Phrase {
        switch self {
        case .one: includesThisDevice ? .web("security.endCurrentTitle") : .web("security.endOneTitle", ["device": .string(device)])
        case .others: .web("security.endOthersTitle")
        case .all: .web("security.endAllTitle")
        case .household: .web("household.endAllHouseholdDialogTitle")
        }
    }

    public var explanation: Phrase {
        switch self {
        case .one: .web(includesThisDevice ? "security.endCurrentBody" : "security.endOneBody")
        case .others: .web("security.endOthersBody")
        case .all: .web("security.endAllBody")
        case .household: .web("household.endAllHouseholdDialogBody")
        }
    }

    /// The first is what the keyboard's button does: with changes waiting, the
    /// one that keeps them.
    /// - Parameters:
    ///   - pending: changes not sent yet.
    ///   - unsaved: changes the server refused, which sending cannot save.
    public func actions(pending: Int, unsaved: Int) -> [ReauthAction] {
        if includesThisDevice, pending > 0 {
            return [ReauthAction(label: .web("security.endSendFirst"), isDestructive: false, sendsFirst: true),
                    ReauthAction(label: .web("security.endDiscard"), isDestructive: true)]
        }
        let (key, isDestructive) = switch self {
        case .one: ("security.endOne", !includesThisDevice || unsaved > 0)
        case .others: ("security.endOthers", true)
        case .all: ("security.endAll", unsaved > 0)
        case .household: ("household.endAllHouseholdButton", true)
        }
        return [ReauthAction(label: .web(key), isDestructive: isDestructive)]
    }

    /// What goes with this device's session, said before the password is typed.
    public func losses(pending: Int, unsaved: Int) -> [Phrase] {
        guard includesThisDevice else { return [] }
        return (pending > 0 ? [.web("security.endPending", ["count": .number(Double(pending))])] : [])
            + (unsaved > 0 ? [.web("session.endSessionUnsaved", ["count": .number(Double(unsaved))])] : [])
    }

    func call(_ client: TRPCClient, _ password: String) async throws -> EndedSessions {
        switch self {
        case .one(let session):
            try await client.call(Procedures.Auth.endSessions,
                                  EndSessionsInput(currentPassword: password, scope: .one, sessionId: session.id))
        case .others:
            try await client.call(Procedures.Auth.endSessions, EndSessionsInput(currentPassword: password, scope: .others))
        case .all:
            try await client.call(Procedures.Auth.endSessions, EndSessionsInput(currentPassword: password, scope: .all))
        case .household:
            try await client.call(Procedures.Household.endHouseholdSessions, CurrentPasswordInput(currentPassword: password))
        }
    }

    func refusal(_ no: TRPCError) -> Phrase {
        switch (self, no.code) {
        case (.household, "FORBIDDEN"): .web("household.endAllHouseholdNotOwner")
        case (.one, "NOT_FOUND"): .web("security.endGone")
        default: Self.passwordRefusal(no)
        }
    }

    /// `reauthRefusalOf` in `ReauthDialog.tsx`.
    static func passwordRefusal(_ no: TRPCError) -> Phrase {
        if no.code == "TOO_MANY_REQUESTS" { return .web("reauth.tooMany") }
        return .web(no.code == "BAD_REQUEST" && PasswordRule.isWrongCurrent(no) ? "reauth.wrong" : "reauth.failed")
    }
}

extension AccountSession {
    /// Ends sessions of this account that are not this device's; `Accounts.leave`
    /// is for the others.
    /// - Parameters:
    ///   - device: the name of the one session, for the confirmation.
    ///   - known: how many others were on the list, for when the answer that
    ///     counts them cannot be read.
    /// - Returns: what to say, and whether it was done.
    public func end(_ ending: SessionEnding, password: String, device: String, known: Int) async -> (done: Bool, says: Phrase) {
        var ended = known
        if let failure = await settle(refused: ending.refusal, { ended = try await ending.call(client, password).ended }) {
            return (false, failure)
        }
        if case .one = ending { return (true, .web("security.endedOne", ["device": .string(device)])) }
        return (true, .web("security.endedOthers", ["count": .number(Double(ended))]))
    }
}

/// `src/components/session/ChangePasswordForm.tsx`.
public struct PasswordChange: Equatable, Sendable {
    public var current = ""
    public var new = ""
    public var again = ""

    public init() {}

    /// All that can be said without asking the server, at once.
    public var problems: [Phrase] {
        var problems: [Phrase] = []
        if current.isEmpty { problems.append(.web("password.missingCurrent")) }
        if !PasswordRule.isLongEnough(new) {
            problems.append(.web("password.newPasswordTooShort", ["min": .number(Double(PasswordRule.shortest))]))
        }
        if new != again { problems.append(.web("password.mismatch")) }
        return problems
    }

    static func refusal(_ no: TRPCError) -> Phrase {
        switch no.code {
        case "TOO_MANY_REQUESTS": return .web("password.tooMany")
        case "BAD_REQUEST":
            if PasswordRule.isWrongCurrent(no) { return .web("password.wrongCurrent") }
            return .web(PasswordRule.isIdentity(no) ? "password.identity" : "password.tooEasy")
        default: return .web("password.failed")
        }
    }
}
