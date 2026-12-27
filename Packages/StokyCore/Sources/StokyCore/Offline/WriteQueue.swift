import Foundation
import Observation
import StokyAPI

/// One change waiting to reach the server: the web's `QueuedOp`.
public struct QueuedOperation: Codable, Hashable, Sendable, Identifiable {
    /// Also the idempotency key. Minted once, kept across every attempt.
    public var id = UUID()
    public var path: String
    /// Without the replay envelope, which is added on the way out.
    public var input: JSONValue
    /// The household in force when this was composed; "" when none was known.
    public var householdId: String
    /// A catalogue key and its values, never a rendered sentence: the language
    /// may change while this waits.
    public var labelKey: String
    public var labelValues: [String: JSONValue] = [:]
    public var createdAt = Date()
    /// Strikes: answers from Stoky that meant "later".
    public var attempts = 0
    /// The undo window: not sent before this instant.
    public var holdUntil: Date?
    /// On disk before the first send. What tells "never sent" from "may
    /// already be applied".
    public var firstAttemptAt: Date?
}

/// Why a change is not going to be sent again.
public enum FailureReason: String, Codable, CaseIterable, Sendable {
    /// The count and the shelf disagree, and only a person can look.
    case needsReconciliation
    /// A scan only a person can name.
    case needsReview
    case wrongHousehold
    case refused
    case exhausted
    /// First sent so long ago that the server may have forgotten it already
    /// applied it (stoky's `ISSUES.md`, OFFLINE-1). `retry` means "it did not
    /// happen, send it".
    case mayBeSaved
}

public struct FailedOperation: Codable, Hashable, Sendable, Identifiable {
    public var operation: QueuedOperation
    public var reason: FailureReason
    public var id: UUID { operation.id }
}

public struct QueueState: Equatable, Sendable {
    public enum Activity: Sendable {
        case idle, sending
        /// Stops the drain and keeps everything.
        case needsSignIn
    }

    public internal(set) var pending: [QueuedOperation] = []
    public internal(set) var failed: [FailedOperation] = []
    public internal(set) var activity = Activity.idle
    /// The last enqueue was refused for want of room, and there is still none.
    public internal(set) var full = false
    /// False while what is on the device cannot be read, as when the phone has
    /// not been unlocked since it started. Nothing is sent or written then.
    public internal(set) var loaded = false
    /// Some of what was on the device did not parse. The file was set aside.
    public internal(set) var damaged = false
    /// The last save failed, so what is pending goes when the app does.
    public internal(set) var unsaved = false
    /// Eight answers in a row did not come from Stoky.
    public internal(set) var answeredByAnother = false
}

public struct DrainReport: Equatable, Sendable {
    /// Above zero, the server changed: refetch, once.
    public var sent = 0
    public var needsSignIn = false
    /// Call `drain` again after this many seconds. `nil` when nothing is
    /// waiting that time alone would send, or another drain is running.
    public var retryIn: TimeInterval?
}

public enum EnqueueError: Error {
    /// The newest change is refused rather than the oldest dropped.
    case full
}

/// The changes made without a signal: `stoky/src/lib/offline/queue.ts`, with
/// its `sender.ts`.
///
/// On the main actor, so a change is in `state` and on disk before the tap that
/// made it returns, and only a send in flight can interleave with anything.
/// One per account: two would each write the whole file.
// shortcut: each change rewrites the file on the main thread, under a tenth of
// a megabyte when full; append to a log if a tap ever stutters.
@MainActor
@Observable
public final class WriteQueue {
    public static let maxPending = 200
    /// The server remembers what it applied for 90 days
    /// (`REPLAY_RETENTION_DAYS`); the rest is for a wrong clock.
    static let resendLimit: TimeInterval = 80 * 24 * 60 * 60
    static let foreignAnswerLimit = 8

    public private(set) var state = QueueState()

    @ObservationIgnored var file: QueueFile
    @ObservationIgnored private let client: TRPCClient
    @ObservationIgnored private let userId: String
    @ObservationIgnored private var householdId: String
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let random: () -> Double

    @ObservationIgnored private var draining = false
    @ObservationIgnored private var inFlight: UUID?
    /// Sends in a row that Stoky did not answer. They only lengthen the wait.
    @ObservationIgnored private var unanswered = 0
    @ObservationIgnored private var foreignAnswers = 0
    /// From `Retry-After`: a drain before this would only earn a strike.
    @ObservationIgnored private var notBefore = Date.distantPast
    /// Where each discarded change stood, for `restore`.
    @ObservationIgnored private var discardedAt: [UUID: Int] = [:]

    /// - Parameters:
    ///   - householdId: "" while none is known, and nothing is sent until
    ///     `setHousehold` says.
    ///   - root: the directory that holds every account's own.
    public init(client: TRPCClient, userId: String, householdId: String, root: URL,
                now: @escaping () -> Date = { Date() },
                random: @escaping () -> Double = { Double.random(in: 0..<1) }) {
        self.client = client
        self.userId = userId
        self.householdId = householdId
        self.now = now
        self.random = random
        file = QueueFile(directory: AccountDirectory.url(for: client.server, userId: userId, in: root))
        load()
    }

    // MARK: Composing

    /// Only the six replayable procedures take a `Replayed` input, so nothing
    /// else can be queued. Call `drain` afterwards.
    @discardableResult
    public func enqueue<Input, Output>(
        _ procedure: Procedure<Replayed<Input>, Output>, _ input: Input,
        labelKey: String, labelValues: [String: JSONValue] = [:], hold: TimeInterval = 0
    ) throws -> UUID {
        load()
        guard state.pending.count < Self.maxPending else {
            commit { $0.full = true }
            throw EnqueueError.full
        }
        let created = now()
        let op = QueuedOperation(
            path: procedure.path, input: try input.jsonValue(), householdId: householdId,
            labelKey: labelKey, labelValues: labelValues, createdAt: created,
            holdUntil: hold > 0 ? created + hold : nil)
        commit { $0.pending.append(op) }
        return op.id
    }

    /// The household as the server now reports it. What was composed before any
    /// was known is bound to it for good: "" is not a wildcard, since the
    /// server would write such a change into whichever household came next.
    public func setHousehold(_ id: String) {
        householdId = id
        bindUnstamped()
    }

    // MARK: Undoing

    /// Takes back a change that has not been sent. False when it is too late.
    @discardableResult
    public func cancel(_ id: UUID) -> Bool {
        guard id != inFlight, state.pending.contains(where: { $0.id == id }) else { return false }
        commit { $0.pending.removeAll { $0.id == id } }
        return true
    }

    /// How long an undo may still be offered for this change. Zero when it
    /// cannot be, for any reason.
    public func holdRemaining(_ id: UUID) -> TimeInterval {
        guard id != inFlight, let op = state.pending.first(where: { $0.id == id }) else { return 0 }
        return holdRemaining(op)
    }

    private func holdRemaining(_ op: QueuedOperation) -> TimeInterval {
        max(0, op.holdUntil?.timeIntervalSince(now()) ?? 0)
    }

    // MARK: Dealing with what failed

    /// Sends a failed change again under the same id, its strikes cleared.
    /// Call `drain` afterwards.
    public func retry(_ id: UUID) {
        guard let entry = state.failed.first(where: { $0.id == id }) else { return }
        var op = entry.operation
        op.attempts = 0
        // A person has said it never happened, so its age no longer matters.
        if entry.reason == .mayBeSaved { op.firstAttemptAt = nil }
        commit {
            $0.failed.removeAll { $0.id == id }
            // In the order it was made: sent after a later change, it would
            // undo it. Never ahead of the one in flight.
            let place = $0.pending.firstIndex { $0.id != inFlight && $0.createdAt > op.createdAt }
            $0.pending.insert(op, at: place ?? $0.pending.endIndex)
        }
    }

    /// Gives up on a failed change. Returns it, so `restore` can undo that.
    @discardableResult
    public func discard(_ id: UUID) -> FailedOperation? {
        guard let index = state.failed.firstIndex(where: { $0.id == id }) else { return nil }
        let entry = state.failed[index]
        discardedAt[id] = index
        commit { $0.failed.removeAll { $0.id == id } }
        return entry
    }

    /// Puts a discarded change back where it was. Nothing when it already is.
    public func restore(_ entry: FailedOperation) {
        guard !state.failed.contains(where: { $0.id == entry.id }),
              !state.pending.contains(where: { $0.id == entry.id }) else { return }
        let index = discardedAt.removeValue(forKey: entry.id) ?? state.failed.endIndex
        commit { $0.failed.insert(entry, at: min(index, $0.failed.endIndex)) }
    }

    // MARK: The session

    /// This account signed in again after a 401. Call `drain` afterwards.
    public func signedIn() {
        if state.activity == .needsSignIn { commit { $0.activity = .idle } }
    }

    /// Sign-out: everything of this account's leaves the device. Throws when
    /// the files could not be removed; the changes are gone from memory anyway.
    public func purgeAll() throws {
        state = QueueState()
        state.loaded = true
        do {
            try FileManager.default.removeItem(at: file.url.deletingLastPathComponent())
        } catch let error as CocoaError where error.code == .fileNoSuchFile {}
    }

    // MARK: Sending

    /// Sends what can be sent, in order, one at a time. Call it whenever that
    /// may have changed; while one is running, another returns at once.
    @discardableResult
    public func drain() async -> DrainReport {
        var report = DrainReport()
        guard !draining else { return report }
        draining = true
        defer {
            draining = false
            if state.activity == .sending { commit { $0.activity = .idle } }
        }

        load()
        // Order is correctness: a consume is refused unless the add in front of
        // it has landed. So a head that cannot go yet stops everything.
        while canSend, let op = state.pending.first, holdRemaining(op) == 0, notBefore <= now() {
            if op.householdId != householdId {
                // The server would write it into the session's household.
                fail(op, .wrongHousehold)
                continue
            }
            if let first = op.firstAttemptAt, now().timeIntervalSince(first) > Self.resendLimit {
                fail(op, .mayBeSaved)
                continue
            }

            inFlight = op.id
            commit { state in
                state.activity = .sending
                state.update(op.id) { $0.firstAttemptAt = $0.firstAttemptAt ?? now() }
            }
            let (outcome, retryAfter) = await send(op)
            inFlight = nil

            if outcome == .applied { report.sent += 1 }
            // A sign-out may have emptied the queue meanwhile.
            guard state.pending.contains(where: { $0.id == op.id }) else { continue }

            switch outcome {
            case .applied:
                commit {
                    $0.pending.removeAll { $0.id == op.id }
                    $0.failed.removeAll { Self.supersedes(op, $0.operation) }
                }
            case .auth:
                commit { $0.activity = .needsSignIn }
            case .reconcile:
                fail(op, .needsReconciliation)
            case .review:
                fail(op, .needsReview)
            case .permanent:
                fail(op, .refused)
            case .transient:
                if let retryAfter { notBefore = now() + retryAfter }
                if op.attempts + 1 >= Classify.maxAttempts {
                    fail(op, .exhausted)
                    continue
                }
                commit { $0.update(op.id) { $0.attempts += 1 } }
                return reporting(report)
            case .noAnswer:
                return reporting(report)
            }
        }
        return reporting(report)
    }

    /// False when no wait would help. An unknown household is not another one:
    /// taken for it, every change on the device would fail as `wrongHousehold`.
    private var canSend: Bool {
        state.loaded && state.activity != .needsSignIn && !householdId.isEmpty
    }

    private func reporting(_ report: DrainReport) -> DrainReport {
        var report = report
        report.needsSignIn = state.activity == .needsSignIn
        guard canSend, let head = state.pending.first else { return report }
        let held = max(holdRemaining(head), notBefore.timeIntervalSince(now()))
        let wait = held > 0 ? held : Backoff.delay(attempts: head.attempts + unanswered, random: random)
        // The jitter can come out as nothing, which would be a loop.
        report.retryIn = max(wait, 0.25)
        return report
    }

    private func send(_ op: QueuedOperation) async -> (MutationOutcome, retryAfter: TimeInterval?) {
        guard case .object(var members) = op.input else { return (.permanent, nil) }
        let replay = Replayable(idempotencyKey: op.id, composedByUserId: userId)
        members["idempotencyKey"] = .string(replay.idempotencyKey)
        members["composedByUserId"] = .string(replay.composedByUserId)

        var outcome = MutationOutcome.applied
        var retryAfter: TimeInterval?
        var foreign = false
        do {
            try await client.mutate(path: op.path, json: .object(members),
                                    dateKeys: Procedures.queueable[op.path] ?? [])
        } catch {
            outcome = Classify.outcome(of: error, path: op.path)
            if case TRPCClientError.server(let verdict) = error {
                retryAfter = verdict.retryAfter.map(TimeInterval.init)
            }
            if case TRPCClientError.notTRPC = error { foreign = true }
        }

        if outcome == .noAnswer {
            unanswered += 1
            if foreign { foreignAnswers += 1 }
        } else {
            unanswered = 0
            foreignAnswers = 0
        }
        state.answeredByAnother = foreignAnswers >= Self.foreignAnswerLimit
        return (outcome, retryAfter)
    }

    private func fail(_ op: QueuedOperation, _ reason: FailureReason) {
        commit { state in
            guard let index = state.pending.firstIndex(where: { $0.id == op.id }) else { return }
            state.failed.append(FailedOperation(operation: state.pending.remove(at: index), reason: reason))
        }
    }

    /// Whether `newer`, once landed, makes the failed `older` moot: a later
    /// edit of the same item that set every field `older` set. Retried, `older`
    /// would put back what the person had since changed.
    private static func supersedes(_ newer: QueuedOperation, _ older: QueuedOperation) -> Bool {
        guard newer.path == Procedures.Shopping.updateItem.path, older.path == newer.path,
              older.createdAt < newer.createdAt, older.input["id"] == newer.input["id"],
              case .object(let old) = older.input, case .object(let new) = newer.input else { return false }
        return old.keys.allSatisfy { new[$0] != nil }
    }

    // MARK: Keeping

    /// Every change to the lists goes through here, so none can skip the disk.
    /// A save that fails loses nothing yet: it is said, and tried again with
    /// the next change.
    private func commit(_ change: (inout QueueState) -> Void) {
        var next = state
        change(&next)
        next.full = next.full && next.pending.count >= Self.maxPending
        if next.pending != state.pending || next.failed != state.failed || state.unsaved {
            next.unsaved = !(next.loaded && save(next))
        }
        if next != state { state = next }
    }

    private func save(_ state: QueueState) -> Bool {
        do {
            try file.save(pending: state.pending, failed: state.failed)
            return true
        } catch {
            return false
        }
    }

    /// Reads the device, until it has been read once. What was composed while
    /// it could not be goes behind what was there.
    private func load() {
        guard !state.loaded, let saved = try? file.load(now: now()) else { return }
        var next = state
        next.pending = saved.contents.pending + state.pending
        next.failed = saved.contents.failed + state.failed
        next.damaged = saved.damaged
        next.loaded = true
        // Not on disk as it stands, so the commit below writes it.
        next.unsaved = saved.damaged || !state.pending.isEmpty
        state = next
        commit { _ in }
        bindUnstamped()
    }

    private func bindUnstamped() {
        guard !householdId.isEmpty else { return }
        commit { state in
            for index in state.pending.indices where state.pending[index].householdId.isEmpty {
                state.pending[index].householdId = householdId
            }
            for index in state.failed.indices where state.failed[index].operation.householdId.isEmpty {
                state.failed[index].operation.householdId = householdId
            }
        }
    }
}

private extension QueueState {
    mutating func update(_ id: UUID, _ change: (inout QueuedOperation) -> Void) {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return }
        change(&pending[index])
    }
}
