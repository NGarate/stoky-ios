import Foundation

/// When the write queue sends: `stoky/src/components/offline/WriteQueueProvider.tsx`.
/// Everything that may send comes through here, so there is one drain and one
/// timer, whatever happens at the same time.
@MainActor
final class Outbox {
    private let queue: WriteQueue
    private let alarm: Alarm
    private var running: Task<Void, Never>?
    private var again = false
    private var isOnline = true
    var onReport: @MainActor (DrainReport) -> Void = { _ in }

    init(_ queue: WriteQueue, timing: Timing) {
        self.queue = queue
        alarm = Alarm(timing)
    }

    /// Sends now, whatever wait was set. Asked for during a send, it is one
    /// more pass after it.
    func start() {
        again = true
        guard running == nil else { return }
        running = Task {
            while again {
                again = false
                alarm.cancel()
                let report = await queue.drain()
                if let wait = report.retryIn { sendAgain(in: wait) }
                onReport(report)
            }
            running = nil
        }
    }

    /// Without a network it would only spend battery: its return is what sends.
    private func sendAgain(in seconds: TimeInterval) {
        if isOnline { alarm.set(in: seconds) { [weak self] in await self?.send() } }
    }

    /// `start`, and until it is over.
    func send() async {
        start()
        await running?.value
    }

    /// A change was added at the end. A wait already set still stands, being
    /// the first change's: sending now would cost that one a strike for each
    /// tap. A drain that is running gets to the new one by itself.
    func added() {
        if isOnline, running == nil, !alarm.isSet { start() }
    }

    /// The network came, went or changed.
    func network(isOnline: Bool) {
        self.isOnline = isOnline
        if isOnline { start() } else { alarm.cancel() }
    }

    /// For the seconds iOS gives an app that was left: sends, waiting for the
    /// changes that can still be undone and not for a server that is away.
    func finish() async {
        await send()
        while let head = queue.state.pending.first, queue.holdRemaining(head.id) > 0, alarm.isSet {
            await alarm.wait()
        }
    }
}
