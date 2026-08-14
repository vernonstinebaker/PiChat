import Foundation

// MARK: - Retry classification

/// Classifies provider/network errors as transient (safe to retry) or fatal.
/// Fail-closed: unknown errors are not retryable unless their message matches
/// a known transient-failure keyword.
public enum RetryClassifier {
    /// HTTP status codes that indicate a transient server-side condition.
    public static let retryableHTTPStatuses: Set<Int> = [408, 429, 500, 502, 503, 504, 529]

    /// Message fragments indicating the request payload no longer fits the
    /// model's context. Never retryable — the same request will fail again.
    private static let contextOverflowFragments = [
        "context length",
        "context window",
        "maximum context",
        "too many tokens",
        "prompt is too long"
    ]

    /// Message fragments indicating the requested model does not exist on the
    /// target server. Some gateways report these as 5xx; they are permanent.
    private static let modelNotFoundFragments = [
        "model_not_found",
        "no available channel",
        "model not found",
        "does not exist"
    ]

    /// Message fragments indicating a transient condition for otherwise
    /// unclassified errors.
    private static let transientFragments = [
        "overloaded",
        "rate limit",
        "rate_limit",
        "too many requests",
        "temporarily unavailable",
        "service unavailable",
        "connection reset",
        "connection refused",
        "connection lost",
        "timeout",
        "timed out"
    ]

    public static func isRetryable(_ error: Error) -> Bool {
        if error is CancellationError {
            return false
        }
        if let providerError = error as? ProviderError {
            return isRetryable(providerError)
        }
        if let urlError = error as? URLError {
            return isRetryable(urlError)
        }
        return hasTransientFragment(error.localizedDescription)
    }

    public static func isRetryable(_ error: ProviderError) -> Bool {
        switch error {
        case .noConnection:
            return true
        case let .httpError(statusCode, message, _):
            if isContextOverflow(message) || isModelNotFound(message) {
                return false
            }
            return retryableHTTPStatuses.contains(statusCode)
        case let .networkError(inner):
            if let urlError = inner as? URLError {
                return isRetryable(urlError)
            }
            return hasTransientFragment(inner.localizedDescription)
        case let .apiError(message):
            if isContextOverflow(message) || isModelNotFound(message) {
                return false
            }
            return hasTransientFragment(message)
        case .invalidURL, .encodingError:
            return false
        }
    }

    public static func isRetryable(_ error: URLError) -> Bool {
        switch error.code {
        case .networkConnectionLost, .timedOut, .cannotConnectToHost:
            true
        default:
            false
        }
    }

    private static func isContextOverflow(_ message: String) -> Bool {
        let lowercased = message.lowercased()
        return contextOverflowFragments.contains { lowercased.contains($0) }
    }

    private static func isModelNotFound(_ message: String) -> Bool {
        let lowercased = message.lowercased()
        return modelNotFoundFragments.contains { lowercased.contains($0) }
    }

    private static func hasTransientFragment(_ message: String) -> Bool {
        let lowercased = message.lowercased()
        return transientFragments.contains { lowercased.contains($0) }
    }
}

// MARK: - Retry policy

/// Exponential backoff schedule for transient provider failures.
public struct RetryPolicy: Sendable {
    /// Total attempts including the first (1 disables retry entirely).
    public let maxAttempts: Int
    public let baseDelay: TimeInterval
    public let maxDelay: TimeInterval

    public static let standard = RetryPolicy(maxAttempts: 3, baseDelay: 0.5, maxDelay: 8)

    /// Upper bound for a server-provided `Retry-After` hint so a remote
    /// server cannot stall the agent indefinitely.
    public static let maxRetryAfterDelay: TimeInterval = 30

    public init(maxAttempts: Int, baseDelay: TimeInterval, maxDelay: TimeInterval) {
        self.maxAttempts = max(1, maxAttempts)
        self.baseDelay = baseDelay
        self.maxDelay = maxDelay
    }

    /// Delay before the given attempt's successor (attempt 1 is the initial
    /// request). A server-provided `retryAfter` wins when larger, bounded by
    /// `maxRetryAfterDelay`.
    public func delay(forAttempt attempt: Int, retryAfter: TimeInterval? = nil) -> TimeInterval {
        let exponential = min(maxDelay, baseDelay * pow(2, Double(max(1, attempt) - 1)))
        guard let retryAfter, retryAfter > exponential else { return exponential }
        return min(retryAfter, RetryPolicy.maxRetryAfterDelay)
    }

    /// Parses a `Retry-After` header value: integer seconds or HTTP-date.
    /// Returns 0 for dates already in the past, nil when unparseable.
    public static func parseRetryAfter(_ value: String?) -> TimeInterval? {
        guard let value, !value.isEmpty else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        if let seconds = Double(trimmed) {
            return max(0, seconds)
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        guard let date = formatter.date(from: trimmed) else { return nil }
        return max(0, date.timeIntervalSinceNow)
    }
}
