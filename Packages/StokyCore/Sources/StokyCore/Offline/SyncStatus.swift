/// What the interface says about the queue, as one word:
/// `stoky/src/lib/offline/status.ts`, plus `notStoky`.
public enum SyncState: CaseIterable, Sendable {
    case synced
    case pending
    case syncing
    case needsSignIn
    case needsReconciliation
    case needsReview
    case failed
    case unsaved
    /// Something that is not Stoky keeps answering: a captive portal, a proxy.
    case notStoky
    case full
    /// The changes on the device could not be read, all or some of them.
    case unrepresented

    /// Whether it needs a person, and so goes in the assertive region.
    public var isUrgent: Bool {
        switch self {
        case .synced, .pending, .syncing: false
        default: true
        }
    }
}

public struct SyncStatus: Equatable, Sendable {
    public var state: SyncState
    /// How many changes the state is about.
    public var count: Int

    /// Ordered by what someone has to do about it, hardest first.
    public init(of queue: QueueState) {
        let pending = queue.pending.count
        let toReconcile = queue.failed.count { $0.reason == .needsReconciliation }
        let toReview = queue.failed.count { $0.reason == .needsReview }
        let otherFailures = queue.failed.count - toReconcile - toReview

        (state, count) = if !queue.loaded {
            (.unrepresented, pending)
        } else if queue.activity == .needsSignIn {
            (.needsSignIn, pending)
        } else if toReconcile > 0 {
            (.needsReconciliation, toReconcile)
        } else if toReview > 0 {
            (.needsReview, toReview)
        } else if otherFailures > 0 {
            (.failed, otherFailures)
        } else if queue.damaged {
            (.unrepresented, pending)
        } else if queue.unsaved, pending > 0 {
            (.unsaved, pending)
        } else if queue.answeredByAnother, pending > 0 {
            (.notStoky, pending)
        } else if queue.full {
            (.full, pending)
        } else if queue.activity == .sending {
            (.syncing, pending)
        } else if pending > 0 {
            (.pending, pending)
        } else {
            (.synced, 0)
        }
    }
}
