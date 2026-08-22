import Foundation
@testable import PiChat
import Testing

// MARK: - Retry classification

struct RetryClassifierTests {
    @Test func `retryable http statuses`() {
        for code in [408, 429, 500, 502, 503, 504, 529] {
            #expect(
                RetryClassifier.isRetryable(ProviderError.httpError(statusCode: code, message: "server hiccup")),
                "HTTP \(code) should be retryable"
            )
        }
    }

    @Test func `non-retryable http statuses`() {
        for code in [400, 401, 403, 404, 405, 422] {
            #expect(
                !RetryClassifier.isRetryable(ProviderError.httpError(statusCode: code, message: "nope")),
                "HTTP \(code) should not be retryable"
            )
        }
    }

    @Test func `context overflow is never retryable`() {
        #expect(!RetryClassifier.isRetryable(
            ProviderError.httpError(statusCode: 429, message: "maximum context length exceeded")
        ))
        #expect(!RetryClassifier.isRetryable(
            ProviderError.apiError("prompt is too long: context window exceeded")
        ))
    }

    @Test func `retryable network errors`() {
        for code: URLError.Code in [.networkConnectionLost, .timedOut, .cannotConnectToHost] {
            #expect(RetryClassifier.isRetryable(ProviderError.networkError(URLError(code))))
            #expect(RetryClassifier.isRetryable(URLError(code)))
        }
    }

    @Test func `non-retryable network errors`() {
        #expect(!RetryClassifier.isRetryable(URLError(.notConnectedToInternet)))
        #expect(!RetryClassifier.isRetryable(URLError(.badURL)))
        #expect(!RetryClassifier.isRetryable(URLError(.cancelled)))
        #expect(!RetryClassifier.isRetryable(CancellationError()))
    }

    @Test func `noConnection is retryable`() {
        #expect(RetryClassifier.isRetryable(ProviderError.noConnection(endpoint: "http://retry.local")))
    }

    @Test func `invalidURL and encodingError are not retryable`() {
        #expect(!RetryClassifier.isRetryable(ProviderError.invalidURL))
        #expect(!RetryClassifier.isRetryable(ProviderError.encodingError(
            NSError(domain: "test", code: 1)
        )))
    }

    @Test func `api error keyword fallback`() {
        #expect(RetryClassifier.isRetryable(ProviderError.apiError("The server is overloaded")))
        #expect(RetryClassifier.isRetryable(ProviderError.apiError("Rate limit reached, slow down")))
        #expect(RetryClassifier.isRetryable(ProviderError.apiError("service unavailable, retry later")))
        #expect(!RetryClassifier.isRetryable(ProviderError.apiError("Invalid model name")))
    }

    @Test func `unknown error message fallback`() {
        let retryable = NSError(
            domain: "test", code: 1,
            userInfo: [NSLocalizedDescriptionKey: "connection reset by peer"]
        )
        #expect(RetryClassifier.isRetryable(retryable))

        let fatal = NSError(
            domain: "test", code: 1,
            userInfo: [NSLocalizedDescriptionKey: "malformed JSON payload"]
        )
        #expect(!RetryClassifier.isRetryable(fatal))
    }
}

// MARK: - Backoff schedule

struct RetryPolicyDelayTests {
    private func approx(_ a: TimeInterval, _ b: TimeInterval) -> Bool {
        abs(a - b) < 0.0001
    }

    @Test func `exponential backoff doubles and caps at maxDelay`() {
        let policy = RetryPolicy(maxAttempts: 5, baseDelay: 0.1, maxDelay: 0.8)
        #expect(approx(policy.delay(forAttempt: 1), 0.1))
        #expect(approx(policy.delay(forAttempt: 2), 0.2))
        #expect(approx(policy.delay(forAttempt: 3), 0.4))
        #expect(approx(policy.delay(forAttempt: 4), 0.8))
        #expect(approx(policy.delay(forAttempt: 5), 0.8))
    }

    @Test func `honors retry-after when larger than policy delay`() {
        let policy = RetryPolicy(maxAttempts: 3, baseDelay: 0.1, maxDelay: 1)
        #expect(approx(policy.delay(forAttempt: 1, retryAfter: 5), 5))
        #expect(approx(policy.delay(forAttempt: 3, retryAfter: 0.05), 0.4))
    }

    @Test func `caps retry-after at upper bound`() {
        let policy = RetryPolicy(maxAttempts: 3, baseDelay: 0.1, maxDelay: 1)
        #expect(approx(policy.delay(forAttempt: 1, retryAfter: 120), RetryPolicy.maxRetryAfterDelay))
    }

    @Test func `standard policy retries with sane defaults`() {
        #expect(RetryPolicy.standard.maxAttempts >= 2)
        #expect(RetryPolicy.standard.baseDelay > 0)
        #expect(RetryPolicy.standard.maxDelay >= RetryPolicy.standard.baseDelay)
    }
}

// MARK: - Retry-After header parsing

struct RetryAfterParsingTests {
    private let httpDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return formatter
    }()

    @Test func `parses integer seconds`() {
        #expect(RetryPolicy.parseRetryAfter("30") == 30)
        #expect(RetryPolicy.parseRetryAfter("0") == 0)
    }

    @Test func `parses http date`() {
        let target = Date().addingTimeInterval(120)
        let parsed = RetryPolicy.parseRetryAfter(httpDateFormatter.string(from: target))
        #expect(parsed != nil)
        if let parsed {
            #expect(abs(parsed - 120) < 5, "parsed \(parsed), expected ~120")
        }
    }

    @Test func `past http date clamps to zero`() {
        let past = Date().addingTimeInterval(-300)
        let parsed = RetryPolicy.parseRetryAfter(httpDateFormatter.string(from: past))
        #expect(parsed == 0)
    }

    @Test func `nil empty and invalid values`() {
        #expect(RetryPolicy.parseRetryAfter(nil) == nil)
        #expect(RetryPolicy.parseRetryAfter("") == nil)
        #expect(RetryPolicy.parseRetryAfter("soon") == nil)
    }
}

// MARK: - Model-not-found is permanent even inside 5xx

struct RetryModelNotFoundTests {
    @Test func `model not found 503 is not retryable`() {
        let error = ProviderError.httpError(
            statusCode: 503,
            message: #"{"error":{"code":"model_not_found","message":"No available channel for model mlx-community/NVIDIA-Nemotron-3.5-Lightning-30B-A3B-4bit under group cachellm (distributor)","type":"AgnesAI_error"}}"#
        )
        #expect(!RetryClassifier.isRetryable(error))
    }

    @Test func `plain 503 remains retryable`() {
        #expect(RetryClassifier.isRetryable(ProviderError.httpError(statusCode: 503, message: "upstream hiccup")))
    }

    @Test func `model not found api error is not retryable`() {
        #expect(!RetryClassifier.isRetryable(ProviderError.apiError("model not found: unknown-model")))
    }
}
