import SwiftUI

/// The seconds iOS gives an app that has just been left, when it asks.
final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    static func run(_ work: @escaping () async -> Void) {
        let time = BackgroundTime()
        time.id = UIApplication.shared.beginBackgroundTask { time.end() }
        Task {
            await work()
            time.end()
        }
    }

    /// Exactly once, or iOS ends the app.
    private func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
