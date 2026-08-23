import Foundation
@testable import PiChat
import Testing

struct RawUsageTests {
    @Test func `decodes cached tokens from prompt tokens details`() throws {
        let json = """
        {
            "prompt_tokens": 1000,
            "completion_tokens": 50,
            "total_tokens": 1050,
            "prompt_tokens_details": { "cached_tokens": 900 }
        }
        """.data(using: .utf8)!
        let usage = try JSONDecoder().decode(RawUsage.self, from: json)
        #expect(usage.promptTokens == 1000)
        #expect(usage.completionTokens == 50)
        #expect(usage.totalTokens == 1050)
        #expect(usage.cachedTokens == 900)
    }

    @Test func `missing prompt tokens details yields zero cached tokens`() throws {
        let json = """
        {
            "prompt_tokens": 1000,
            "completion_tokens": 50,
            "total_tokens": 1050
        }
        """.data(using: .utf8)!
        let usage = try JSONDecoder().decode(RawUsage.self, from: json)
        #expect(usage.cachedTokens == 0)
    }

    @Test func `missing cached tokens key yields zero`() throws {
        let json = """
        {
            "prompt_tokens": 10,
            "total_tokens": 10,
            "prompt_tokens_details": {}
        }
        """.data(using: .utf8)!
        let usage = try JSONDecoder().decode(RawUsage.self, from: json)
        #expect(usage.cachedTokens == 0)
        #expect(usage.completionTokens == nil)
    }
}
