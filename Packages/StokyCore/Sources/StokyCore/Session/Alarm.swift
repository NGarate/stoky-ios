import Foundation

/// The time, which a test holds still.
@MainActor
public struct Timing {
    var now: @MainActor () -> Date = { Date() }
    var sleep: @MainActor (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }

    public init() {}
}

/// One wait at a time: setting it again forgets the one before.
@MainActor
final class Alarm {
    private let timing: Timing
    private var task: Task<Void, Never>?

    init(_ timing: Timing) { self.timing = timing }

    var isSet: Bool { task != nil }

    func set(in seconds: TimeInterval, _ ring: @escaping @MainActor () async -> Void) {
        cancel()
        task = Task {
            try? await timing.sleep(seconds)
            guard !Task.isCancelled else { return }
            // Before ringing: what it rings for may cancel or set it, and must
            // not cancel itself.
            task = nil
            await ring()
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
    }

    /// Until it has rung and what it rang for is over.
    func wait() async { await task?.value }
}
