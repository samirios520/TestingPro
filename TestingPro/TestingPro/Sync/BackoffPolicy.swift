import Foundation

/// Exponential backoff with jitter: 2s, 4s, 8s ... capped at 5 minutes.
/// Jitter stops a fleet of phones that regained signal together from hitting the server in lockstep.
struct BackoffPolicy: Sendable, Equatable {
    var base: TimeInterval
    var multiplier: Double
    var maxDelay: TimeInterval
    var jitter: Double   // 0.2 => +/-20%

    init(base: TimeInterval = 2, multiplier: Double = 2, maxDelay: TimeInterval = 300, jitter: Double = 0.2) {
        self.base = base
        self.multiplier = multiplier
        self.maxDelay = maxDelay
        self.jitter = jitter
    }

    /// - Parameters:
    ///   - attempts: how many attempts have failed so far (>= 1).
    ///   - random: a value in 0...1; 0.5 means "no jitter". Injectable for tests.
    func delay(afterAttempts attempts: Int, random: Double = 0.5) -> TimeInterval {
        let exponent = Double(max(0, attempts - 1))
        let raw = min(maxDelay, base * pow(multiplier, exponent))
        let factor = 1 + jitter * (random * 2 - 1)
        return raw * factor
    }
}
