import Foundation

/// `stoky/src/lib/offline/backoff.ts`: full jitter, capped at 30 seconds.
public enum Backoff {
    public static let maxDelay: TimeInterval = 30

    /// `random` is injected so a test can pin it; the app passes a real one.
    public static func delay(attempts: Int, random: () -> Double = { Double.random(in: 0..<1) }) -> TimeInterval {
        let ceiling = min(maxDelay, pow(2, Double(max(0, attempts))))
        return (random() * ceiling * 1000).rounded(.down) / 1000
    }
}
