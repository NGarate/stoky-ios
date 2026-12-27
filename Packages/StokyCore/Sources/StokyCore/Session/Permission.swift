import StokyAPI

/// Whether a role may do something, as far as the device knows.
public enum Permission: Sendable {
    case allowed
    case refused
    /// The role has not been learnt yet. A screen chooses: Compra lets a person
    /// tick, a list's detail hides what may be refused.
    case unknown
}

/// The server's tiers: `CAPABILITY_ROLES` in `stoky/src/server/trpc/trpc.ts`.
/// It enforces them whatever a screen shows.
public enum Tier: Sendable {
    case household, write, admin

    /// Of the six procedures the queue takes, the two that KITCHEN may use.
    init(queued path: String) {
        let household = [Procedures.Inventory.consumeStock.path, Procedures.Shopping.addItem.path]
        self = household.contains(path) ? .household : .write
    }

    public func permission(for role: HouseholdRole?) -> Permission {
        if self == .household { return .allowed }
        guard let role else { return .unknown }
        return (self == .write ? role.canWrite : role.isAdmin) ? .allowed : .refused
    }
}
