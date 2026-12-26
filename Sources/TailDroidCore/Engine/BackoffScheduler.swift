import Foundation

/// Computes exponential backoff delays with bounded jitter and a hard cap on consecutive attempts
/// to prevent infinite aggressive reconnection loops.
public struct BackoffScheduler: Sendable, Equatable, Hashable {
    public let baseDelay: TimeInterval
    public let maxDelay: TimeInterval
    public let multiplier: Double
    public let jitterFraction: Double
    public let maxConsecutiveAttempts: Int

    public init(
        baseDelay: TimeInterval = 2.0,
        maxDelay: TimeInterval = 120.0,
        multiplier: Double = 2.0,
        jitterFraction: Double = 0.2,
        maxConsecutiveAttempts: Int = 10
    ) {
        let sanitizedBase = max(0.0, baseDelay)
        self.baseDelay = sanitizedBase
        self.maxDelay = max(sanitizedBase, maxDelay)
        self.multiplier = max(1.0, multiplier)
        self.jitterFraction = min(max(0.0, jitterFraction), 1.0)
        self.maxConsecutiveAttempts = max(1, maxConsecutiveAttempts)
    }

    /// Pure deterministic backoff delay calculation for unit testing.
    /// - Parameters:
    ///   - attempt: 1-based attempt number (values `< 1` are treated as `1`).
    ///   - jitterFactor: Deterministic jitter multiplier clamped to `[-1.0, 1.0]`.
    ///     `0.0` produces no jitter; `1.0` adds `+jitterFraction`; `-1.0` subtracts `-jitterFraction`.
    /// - Returns: Computed delay in seconds, guaranteed `>= 0`.
    public func delay(forAttempt attempt: Int, jitterFactor: Double) -> TimeInterval {
        guard baseDelay > 0 else { return 0 }

        let normalizedAttempt = max(1, attempt)
        let exponent = Double(normalizedAttempt - 1)
        let rawDelay = baseDelay * pow(multiplier, exponent)
        let cappedDelay = rawDelay.isFinite ? min(rawDelay, maxDelay) : maxDelay

        let clampedFactor = min(max(jitterFactor, -1.0), 1.0)
        let jitterOffset = cappedDelay * jitterFraction * clampedFactor
        return max(0.0, cappedDelay + jitterOffset)
    }

    /// Computes a randomized backoff delay for the given 1-based attempt number.
    public func delay(forAttempt attempt: Int) -> TimeInterval {
        delay(forAttempt: attempt, jitterFactor: Double.random(in: -1.0...1.0))
    }

    /// Returns `true` once `attempt` exceeds `maxConsecutiveAttempts`, indicating automatic
    /// aggressive retries should stop until a user or network-change trigger occurs.
    public func hasExceededMaxAttempts(_ attempt: Int) -> Bool {
        attempt > maxConsecutiveAttempts
    }

    /// Returns `true` when `failureCount` consecutive failures have reached the retry limit.
    public func shouldPause(afterFailures failureCount: Int) -> Bool {
        failureCount >= maxConsecutiveAttempts
    }

    /// Returns the next retry timestamp for `attempt`, or `nil` if `attempt` exceeds
    /// `maxConsecutiveAttempts`.
    public func nextRetryDate(
        forAttempt attempt: Int,
        from now: Date = Date(),
        jitterFactor: Double? = nil
    ) -> Date? {
        guard !hasExceededMaxAttempts(attempt) else { return nil }
        let seconds = jitterFactor.map { delay(forAttempt: attempt, jitterFactor: $0) }
            ?? delay(forAttempt: attempt)
        return now.addingTimeInterval(seconds)
    }
}
