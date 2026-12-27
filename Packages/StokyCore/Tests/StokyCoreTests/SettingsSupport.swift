import Foundation
import StokyAPI
@testable import StokyCore

extension ScriptedServer.Answer {
    /// A tRPC error with the code and the message the screens read.
    static func no(_ status: Int, _ code: String, _ message: String = "no") -> Self {
        Self(status: status, body: """
        {"error":{"json":{"message":"\(message)","code":-32000,"data":{"code":"\(code)","httpStatus":\(status)}}}}
        """)
    }

    /// As the server said it when it was captured.
    static func contract(_ name: String) throws -> Self {
        Self(body: String(decoding: try StokyCoreTests.contract(name), as: UTF8.self))
    }

    static let wrongPassword = no(400, "BAD_REQUEST", "The current password is not correct")
    static let lost = Self(failure: .timedOut)
}

@MainActor
extension ScriptedServer {
    /// What the last call to a procedure carried.
    func sent(_ path: String) -> JSONValue? {
        calls(to: path).last?.httpBody.flatMap { try? JSONValue.parse($0) }?["json"]
    }
}

/// What a real client sent when the contracts were captured.
func request(_ name: String) throws -> JSONValue? { try JSONValue.parse(contract("requests/\(name)"))["json"] }

/// The key and its values, in the place of the app's catalogue.
func bare(_ key: String, _ arguments: MessageFormat.Arguments) -> String {
    ([key] + arguments.sorted { $0.key < $1.key }.map { "\($0.value)" }).joined(separator: " ")
}

func member(_ id: String, _ role: HouseholdRole, twoFactor: Bool = false) throws -> Member {
    var member = try captured(Procedures.Household.members)[0]
    (member.id, member.role, member.twoFactorEnabled, member.name) = (id, role, twoFactor, "Ana")
    return member
}

func device(_ id: String, current: Bool? = false, screen: DeviceSession.Screen? = nil) throws -> DeviceSession {
    var session = try captured(Procedures.Auth.listSessions)[0]
    (session.id, session.current, session.screen) = (id, current, screen)
    return session
}
