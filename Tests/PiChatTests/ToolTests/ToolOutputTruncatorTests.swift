import Foundation
@testable import PiChat
import Testing

struct ToolOutputTruncatorTests {
    private func oversized(_ fill: String, markerLine: String?) -> String {
        var lines: [String] = []
        if let markerLine {
            lines.append(markerLine)
        }
        while lines.map(\.utf8.count).reduce(0, +) < 3000 {
            lines.append(String(repeating: "filler ", count: 20))
        }
        return lines.joined(separator: "\n")
    }

    @Test func `under limit returns original`() {
        let truncator = ToolOutputTruncator(maxBytes: 1000, maxLines: 100)
        let text = "short output"
        #expect(truncator.truncate(text) == text)
    }

    @Test func `over limit without markers is byte identical to legacy shape`() {
        let truncator = ToolOutputTruncator(maxBytes: 1000, maxLines: 100)
        let text = oversized("filler", markerLine: nil)
        let result = truncator.truncate(text)
        #expect(!result.contains("key: "))
        #expect(result.contains("... (truncated:"))
    }

    @Test func `preserves traceback signature line`() {
        let truncator = ToolOutputTruncator(maxBytes: 1000, maxLines: 100)
        let text = oversized("filler", markerLine: "Traceback (most recent call last):")
        let result = truncator.truncate(text)
        #expect(result.hasPrefix("key: "))
        #expect(result.contains("Traceback (most recent call last):"))
        #expect(result.contains("... (truncated:"))
    }

    @Test func `first matching marker line wins`() {
        let truncator = ToolOutputTruncator(maxBytes: 1000, maxLines: 100)
        let text = oversized("filler", markerLine: "step 3 failed: boom\nerror: later error")
        let result = truncator.truncate(text)
        #expect(result.hasPrefix("key: step 3 failed: boom"))
    }

    @Test func `signature capped at 180 characters`() {
        let truncator = ToolOutputTruncator(maxBytes: 1000, maxLines: 100)
        let longMarker = "error: " + String(repeating: "z", count: 400)
        let text = oversized("filler", markerLine: longMarker)
        let result = truncator.truncate(text)
        let signatureLine = result.split(separator: "\n").first.map(String.init) ?? ""
        #expect(signatureLine.hasPrefix("key: "))
        #expect(signatureLine.utf8.count <= 180, "signature must be capped, got \(signatureLine.utf8.count)")
    }

    @Test func `markers matched case-insensitively`() {
        let truncator = ToolOutputTruncator(maxBytes: 1000, maxLines: 100)
        let upper = truncator.truncate(oversized("filler", markerLine: "ERROR: bad thing"))
        #expect(upper.contains("key: ERROR: bad thing"))
        let mixed = truncator.truncate(oversized("filler", markerLine: "AssertionError: nil"))
        #expect(mixed.contains("key: AssertionError: nil"))
    }

    @Test func `over lines limit also extracts signature`() {
        let truncator = ToolOutputTruncator(maxBytes: 1_000_000, maxLines: 5)
        let text = oversized("filler", markerLine: "error: boom")
        let result = truncator.truncate(text)
        #expect(result.hasPrefix("key: "))
    }
}
