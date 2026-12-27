import StokyAPI

/// A sentence by its catalogue key. The app puts it into words when it draws
/// it (`Messages.text(phrase)`).
public struct Phrase: Equatable, Sendable {
    public let key: String
    public let values: [String: JSONValue]
    /// From the small catalogue of what only the app says.
    public let isAppOnly: Bool

    public static func web(_ key: String, _ values: [String: JSONValue] = [:]) -> Phrase {
        Phrase(key: key, values: values, isAppOnly: false)
    }

    public static func app(_ key: String, _ values: [String: JSONValue] = [:]) -> Phrase {
        Phrase(key: key, values: values, isAppOnly: true)
    }

    /// The values as they are read. `unit` is stored as a token and becomes a
    /// word here, in the number of the amount beside it: `displayLabelValues`
    /// in `stoky/src/lib/inventory/quantity.ts`.
    /// - Parameter translate: the app's `Messages.text`.
    public func arguments(_ translate: Quantity.Translate) -> [String: String] {
        var words = values.compactMapValues { $0.stringValue ?? $0.numberValue.map(Quantity.number) }
        if let unit = words["unit"] {
            let amount = values["quantity"]?.numberValue ?? values["stock"]?.numberValue ?? 1
            words["unit"] = Quantity.unit(unit, count: amount, translate)
        }
        return words
    }
}

extension QueuedOperation {
    /// What the person did, in the words it was queued with.
    public var label: Phrase { .web(labelKey, labelValues) }
}

extension FailureReason {
    /// `REASON_KEY` in `stoky/src/app/(dashboard)/settings/unsaved/page.tsx`.
    public var why: Phrase {
        switch self {
        case .needsReconciliation: .web("offline.reasonNeedsReconciliation")
        case .needsReview: .web("offline.reasonNeedsReview")
        case .wrongHousehold: .web("offline.reasonWrongHousehold")
        case .refused: .web("offline.reasonRefused")
        case .exhausted: .web("offline.reasonExhausted")
        case .mayBeSaved: .app("sync.reasonMayBeSaved")
        }
    }

    /// `statusOf`, there: a question for a person is not a failure.
    public var status: Phrase {
        switch self {
        case .needsReconciliation, .mayBeSaved: .web("offline.unsavedStatusCheck")
        case .needsReview: .web("offline.unsavedStatusName")
        case .wrongHousehold, .refused, .exhausted: .web("offline.unsavedStatusFailed")
        }
    }

    public var tone: Tone {
        switch self {
        case .needsReconciliation, .needsReview, .mayBeSaved: .warn
        case .wrongHousehold, .refused, .exhausted: .danger
        }
    }
}

extension AccountSession {
    /// What the queue's state is for this account: a session that has ended
    /// comes first, whoever found out.
    public var sync: SyncStatus {
        var status = SyncStatus(of: queue.state)
        if needsSignIn {
            status.state = .needsSignIn
            status.count = queue.state.pending.count
        }
        return status
    }

    /// The banner's sentence. Nil when there is nothing to say.
    public var syncPhrase: Phrase? {
        let sync = sync
        let count: [String: JSONValue] = ["count": .number(Double(sync.count))]
        switch sync.state {
        case .synced: return nil
        case .pending: return .web("offline.pending", count)
        case .syncing: return .web("offline.syncing")
        case .needsSignIn:
            let waits = sync.count > 0 || !queue.state.failed.isEmpty
            return .web(waits ? "offline.needsSignin" : "security.passkeysSignedOut")
        case .needsReconciliation: return .web("offline.needsReconciliation", count)
        case .needsReview: return .web("offline.needsReview", count)
        case .failed:
            let areDoubts = queue.state.failed.allSatisfy { $0.reason == .mayBeSaved }
            return areDoubts ? .app("sync.mayBeSaved", count) : .web("offline.failed", count)
        case .unsaved: return .web("offline.unsaved", count)
        case .notStoky: return .app("sync.notStoky", count)
        case .full: return .web("offline.full")
        case .unrepresented: return .web("offline.unrepresented")
        }
    }

    /// Changes when there is something new to say aloud. Waiting and sending
    /// are one: a server that is away has the queue going from one to the other
    /// at each attempt.
    public var spokenSync: SyncState { sync.state == .syncing ? .pending : sync.state }
}
