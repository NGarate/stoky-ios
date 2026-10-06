import Foundation
import StokyAPI

/// One mutation waiting to reach the server. The web's `QueuedOp`
/// (`stoky/src/lib/offline/queue.ts`), persisted the same way: path, input
/// without its replay envelope, the household it was composed under, and a
/// label the screens can render while it waits.
public struct QueuedOperation: Codable, Hashable, Sendable, Identifiable {
    /// Also the idempotency key. Minted here, kept across retries.
    public var id: UUID
    public var path: String
    public var input: JSONValue
    public var householdId: String
    public var labelKey: String
    public var labelValues: [String: String]
    public var createdAt: Date
    /// Responses that reached the server. Transport failures do not count.
    public var attempts: Int
    /// An undo window: the op is not sent before this instant.
    public var holdUntil: Date?

    public init(id: UUID = UUID(), path: String, input: JSONValue, householdId: String,
                labelKey: String, labelValues: [String: String] = [:], createdAt: Date = Date(),
                attempts: Int = 0, holdUntil: Date? = nil) {
        self.id = id
        self.path = path
        self.input = input
        self.householdId = householdId
        self.labelKey = labelKey
        self.labelValues = labelValues
        self.createdAt = createdAt
        self.attempts = attempts
        self.holdUntil = holdUntil
    }
}

/// Why an op left the pending list without succeeding. The web's
/// `FailureReason`, less `wrong-household` folded in as its own case.
public enum FailureReason: String, Codable, Sendable {
    case needsReconciliation
    case needsReview
    case wrongHousehold
    case refused
    case gone
    case invalid
    case exhausted
}

public struct FailedOperation: Codable, Hashable, Sendable, Identifiable {
    public var operation: QueuedOperation
    public var reason: FailureReason
    public var message: String?
    public var id: UUID { operation.id }
}

/// What a drain did, so the caller knows whether to refetch and whether to
/// ask for a sign-in.
public struct DrainReport: Equatable, Sendable {
    public var sent: Int = 0
    public var stoppedForAuth = false
    public var stoppedAtHold = false
    public var retryAfter: TimeInterval?
    public init() {}
}

/// Where the queue is written between launches. GRDB in the app; memory in
/// tests. The queue persists *before* every send, so a request the network
/// delivered but the process did not survive is replayed, not repeated.
public protocol QueueStore: Sendable {
    func load() async throws -> (pending: [QueuedOperation], failed: [FailedOperation])
    func save(pending: [QueuedOperation], failed: [FailedOperation]) async throws
}

public enum EnqueueError: Error, Equatable, Sendable {
    /// Not one of the six replayable procedures.
    case notQueueable(String)
    /// 200 pending ops; the web's `MAX_PENDING`.
    case full
}

/// The write queue. An actor because it is read from every screen and written
/// from outside any of them: the reachability change, the backoff timer, a
/// background refresh. The one piece of client state that is neither the
/// server's nor a view's, the same single exception the web makes with its
/// one zustand store (REDESIGN_PLAN §5.7).
public actor WriteQueue {
    public static let maxPending = 200

    public private(set) var pending: [QueuedOperation] = []
    public private(set) var failed: [FailedOperation] = []

    private let store: QueueStore
    private let send: @Sendable (QueuedOperation) async throws -> JSONValue
    private let now: @Sendable () -> Date

    /// - send: performs the op against the server, adding the replay envelope.
    ///   `TRPCClient.mutate` wrapped with the user's id, in the app.
    public init(store: QueueStore,
                send: @escaping @Sendable (QueuedOperation) async throws -> JSONValue,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.store = store
        self.send = send
        self.now = now
    }

    public func restore() async throws {
        let saved = try await store.load()
        pending = saved.pending
        failed = saved.failed
    }

    @discardableResult
    public func enqueue(_ op: QueuedOperation) async throws -> QueuedOperation {
        guard Procedures.queueable[op.path] != nil else { throw EnqueueError.notQueueable(op.path) }
        guard pending.count < Self.maxPending else { throw EnqueueError.full }
        pending.append(op)
        try await store.save(pending: pending, failed: failed)
        return op
    }

    /// Undo inside the hold window: the op is dropped, never compensated.
    public func cancel(id: UUID) async throws {
        pending.removeAll { $0.id == id }
        try await store.save(pending: pending, failed: failed)
    }

    /// Puts a failed op back at the end of the line with the same id.
    public func retry(id: UUID) async throws {
        guard let index = failed.firstIndex(where: { $0.id == id }) else { return }
        var op = failed.remove(at: index).operation
        op.attempts = 0
        pending.append(op)
        try await store.save(pending: pending, failed: failed)
    }

    public func discard(id: UUID) async throws {
        failed.removeAll { $0.id == id }
        try await store.save(pending: pending, failed: failed)
    }

    /// Sign-out: nothing of this user's may survive on the device.
    public func purgeAll() async throws {
        pending = []
        failed = []
        try await store.save(pending: pending, failed: failed)
    }

    /// Sends ops strictly in order, one at a time, stopping at the first one
    /// that is held, that needs a sign-in, or that the server asked us to
    /// delay. Ordering matters: a consume composed after an add must land
    /// after it or the stock floor refuses it for nothing.
    public func drain(currentHouseholdId: String) async -> DrainReport {
        var report = DrainReport()
        while let op = pending.first {
            if let hold = op.holdUntil, hold > now() {
                report.stoppedAtHold = true
                break
            }
            if !op.householdId.isEmpty, op.householdId != currentHouseholdId {
                await fail(op, .wrongHousehold, message: nil)
                continue
            }
            do {
                try? await store.save(pending: pending, failed: failed)
                _ = try await send(op)
                pending.removeFirst()
                report.sent += 1
                try? await store.save(pending: pending, failed: failed)
            } catch {
                switch Classify.outcome(of: error, path: op.path) {
                case .auth:
                    report.stoppedForAuth = true
                    return report
                case .transient:
                    if Classify.httpStatus(of: error) != nil {
                        pending[0].attempts += 1
                        if pending[0].attempts >= Classify.maxAttempts {
                            await fail(pending[0], .exhausted, message: Self.message(of: error))
                            continue
                        }
                    }
                    if case let TRPCClientError.server(trpc) = error, let seconds = trpc.retryAfter {
                        report.retryAfter = TimeInterval(seconds)
                    }
                    try? await store.save(pending: pending, failed: failed)
                    return report
                case .reconcile:
                    await fail(op, .needsReconciliation, message: Self.message(of: error))
                case .review:
                    await fail(op, .needsReview, message: Self.message(of: error))
                case .permanent:
                    let status = Classify.httpStatus(of: error) ?? 0
                    let reason: FailureReason = status == 404 ? .gone : status == 400 ? .invalid : .refused
                    await fail(op, reason, message: Self.message(of: error))
                }
            }
        }
        return report
    }

    private func fail(_ op: QueuedOperation, _ reason: FailureReason, message: String?) async {
        pending.removeAll { $0.id == op.id }
        failed.append(FailedOperation(operation: op, reason: reason, message: message))
        try? await store.save(pending: pending, failed: failed)
    }

    private static func message(of error: Error) -> String? {
        if case let TRPCClientError.server(trpc) = error { return trpc.message }
        return nil
    }
}

public final class InMemoryQueueStore: QueueStore, @unchecked Sendable {
    private let lock = NSLock()
    private var pending: [QueuedOperation] = []
    private var failed: [FailedOperation] = []
    public private(set) var saves = 0

    public init() {}

    public func load() async throws -> (pending: [QueuedOperation], failed: [FailedOperation]) {
        lock.withLock { (pending, failed) }
    }

    public func save(pending: [QueuedOperation], failed: [FailedOperation]) async throws {
        lock.withLock {
            self.pending = pending
            self.failed = failed
            saves += 1
        }
    }
}
