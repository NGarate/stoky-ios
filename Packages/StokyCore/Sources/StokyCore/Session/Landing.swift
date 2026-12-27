import StokyAPI

/// The three screens a person can start on: `LandingScreen` in the server's schema.
public typealias LandingScreen = DeviceSession.Screen

/// Where the app opens: `landingPath` in `stoky/src/lib/landing.ts`.
public enum Landing: Equatable, Sendable {
    case screen(LandingScreen)
    /// Ask which one, once.
    case ask
    /// Nobody has said yet whether this is the kitchen's account, and asking
    /// it would be wrong.
    case unknown

    /// - Parameter choice: what this person chose on this device. It wins over
    ///   the role: a setting the next launch overrules is not a setting.
    public init(choice: LandingScreen?, role: HouseholdRole?) {
        self = if let choice {
            .screen(choice)
        } else if role == .kitchen {
            .screen(.kitchen)
        } else if role != nil {
            .ask
        } else {
            .unknown
        }
    }
}
