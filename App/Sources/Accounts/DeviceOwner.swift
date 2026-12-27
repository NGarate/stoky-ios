import LocalAuthentication

/// Whether whoever holds the phone is its owner: Face ID, Touch ID or the
/// passcode. Asked before what the server does without a password: setting a
/// member's password, changing a role, removing a member, exporting.
enum DeviceOwner {
    enum Answer {
        case confirmed
        /// Cancelled or failed. The system has already said so.
        case refused
        /// The phone has no passcode, so there is nothing to ask. Not a yes:
        /// say `permission.noPasscode`.
        case noPasscode
    }

    static func confirm() async -> Answer {
        do {
            let confirmed = try await LAContext().evaluatePolicy(
                .deviceOwnerAuthentication, localizedReason: Messages.app("permission.adminReason"))
            return confirmed ? .confirmed : .refused
        } catch let error as LAError where error.code == .passcodeNotSet {
            return .noPasscode
        } catch {
            return .refused
        }
    }
}
