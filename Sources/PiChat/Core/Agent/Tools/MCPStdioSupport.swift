import Foundation

final class StdioPipeCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func append(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        lock.lock()
        data.append(chunk)
        lock.unlock()
    }

    var stringValue: String {
        lock.lock()
        defer { lock.unlock() }
        return String(data: data, encoding: .utf8) ?? ""
    }
}

/// Thread-safe stdout buffer fed by the readabilityHandler (which runs on
/// FileHandle's own queue) and drained by `readStdioLine` on the client actor.
/// The actor must never call the blocking `availableData` — that would freeze
/// its executor and make `terminate()` (the timeout escape hatch) impossible.
final class StdioOutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private var eof = false

    func append(_ chunk: Data) {
        lock.lock()
        data.append(chunk)
        lock.unlock()
    }

    func markEOF() {
        lock.lock()
        eof = true
        lock.unlock()
    }

    var isAtEOF: Bool {
        lock.lock()
        defer { lock.unlock() }
        return eof
    }

    func extractFrame() -> Data? {
        lock.lock()
        defer { lock.unlock() }
        var copy = data
        guard let payload = MCPStdioCodec.extract(from: &copy) else { return nil }
        data = copy
        return payload
    }

    func reset() {
        lock.lock()
        data.removeAll()
        eof = false
        lock.unlock()
    }
}

enum MCPStdioCodec {
    /// MCP stdio frames messages as newline-delimited JSON. (The read side
    /// also tolerates LSP-style Content-Length framing from older servers.)
    static func encode(_ body: JSONValue) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        var payload = try encoder.encode(body)
        payload.append(UInt8(ascii: "\n"))
        return payload
    }

    static func extract(from buffer: inout Data) -> Data? {
        if buffer.isEmpty {
            return nil
        }
        if let framed = extractContentLength(from: &buffer) {
            return framed
        }
        if buffer.first == UInt8(ascii: "{"), let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
            let line = buffer[..<newline]
            buffer.removeSubrange(..<buffer.index(after: newline))
            return Data(line)
        }
        return nil
    }

    private static func extractContentLength(from buffer: inout Data) -> Data? {
        let headerMark = Data("Content-Length:".utf8)
        guard buffer.starts(with: headerMark) else { return nil }
        let separator = Data("\r\n\r\n".utf8)
        guard let sep = buffer.range(of: separator) else { return nil }
        let header = buffer[..<sep.lowerBound]
        guard let headerText = String(data: header, encoding: .utf8) else { return nil }
        let digits = headerText.drop { !$0.isNumber }.prefix { $0.isNumber }
        guard let length = Int(digits), length >= 0 else { return nil }
        let bodyStart = sep.upperBound
        let bodyEnd = buffer.index(bodyStart, offsetBy: length, limitedBy: buffer.endIndex)
        guard let bodyEnd, buffer.distance(from: bodyStart, to: bodyEnd) == length else {
            return nil
        }
        let payload = Data(buffer[bodyStart ..< bodyEnd])
        buffer.removeSubrange(..<bodyEnd)
        return payload
    }
}
