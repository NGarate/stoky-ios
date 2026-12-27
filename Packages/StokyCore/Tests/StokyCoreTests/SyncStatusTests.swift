import Foundation
import Testing
@testable import StokyCore

struct SyncStatusTests {
    private static let op = QueuedOperation(path: "shopping.updateItem", input: ["id": "a"], householdId: "h1", labelKey: "x")

    /// Everything wrong at once, put right from the top down: each state is
    /// said only once nothing above it is true.
    @Test func everyStateInItsOrder() {
        var queue = QueueState()
        queue.pending = [Self.op, Self.op]
        queue.failed = [.refused, .refused, .refused, .needsReview, .needsReview, .needsReconciliation]
            .map { FailedOperation(operation: Self.op, reason: $0) }
        queue.activity = .needsSignIn
        (queue.full, queue.damaged, queue.unsaved, queue.answeredByAnother) = (true, true, true, true)

        var said: [SyncState] = []
        func expect(_ state: SyncState, _ count: Int, _ source: SourceLocation = #_sourceLocation) {
            #expect(SyncStatus(of: queue) == SyncStatus(state, count), sourceLocation: source)
            said.append(state)
        }

        expect(.unrepresented, 2)
        queue.loaded = true
        expect(.needsSignIn, 2)
        queue.activity = .sending
        expect(.needsReconciliation, 1)
        queue.failed.removeLast()
        expect(.needsReview, 2)
        queue.failed.removeLast(2)
        expect(.failed, 3)
        queue.failed = []
        expect(.unrepresented, 2)
        queue.damaged = false
        expect(.unsaved, 2)
        queue.unsaved = false
        expect(.notStoky, 2)
        queue.answeredByAnother = false
        expect(.full, 2)
        queue.full = false
        expect(.syncing, 2)
        queue.activity = .idle
        expect(.pending, 2)
        queue.pending = []
        expect(.synced, 0)

        #expect(Set(said) == Set(SyncState.allCases))
    }

    @Test(arguments: FailureReason.allCases)
    func aFailureIsNeverSynced(reason: FailureReason) {
        var queue = QueueState()
        queue.loaded = true
        queue.failed = [FailedOperation(operation: Self.op, reason: reason)]
        #expect(SyncStatus(of: queue).state != .synced)
        #expect(SyncStatus(of: queue).count == 1)
    }

    @Test func nothingWaitingIsNothingToWarnAbout() {
        var queue = QueueState()
        queue.loaded = true
        (queue.unsaved, queue.answeredByAnother) = (true, true)
        #expect(SyncStatus(of: queue).state == .synced)
    }

    @Test func anUnreadQueueIsNeverSynced() {
        #expect(SyncStatus(of: QueueState()).state == .unrepresented)
    }

    @Test func onlyWhatNeedsAPersonIsUrgent() {
        #expect(SyncState.allCases.filter { !$0.isUrgent } == [.synced, .pending, .syncing])
    }
}

private extension SyncStatus {
    init(_ state: SyncState, _ count: Int) {
        self.init(of: QueueState())
        self.state = state
        self.count = count
    }
}
