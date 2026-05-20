import Foundation

struct ThinkTagStreamNormalizer {
    enum Mode {
        case disabled
        case phiOnly
    }

    private enum Channel {
        case reasoning
        case content
    }

    enum Emission: Equatable {
        case reasoning(String)
        case content(String)
    }

    private let mode: Mode
    private var carry = ""
    private var insideThinkBlock = false
    private static let openTag = "<think>"
    private static let closeTag = "</think>"
    private static let carryLimit = max(openTag.count, closeTag.count) - 1

    init(modelID: String) {
        let lower = modelID.lowercased()
        if lower.contains("phi-4") || lower.contains("phi4") {
            mode = .phiOnly
        } else {
            mode = .disabled
        }
    }

    mutating func ingest(content: String?) -> [Emission] {
        guard let content, !content.isEmpty else { return [] }
        guard mode == .phiOnly else { return [.content(content)] }

        var emissions: [Emission] = []
        var remaining = carry + content
        carry = ""

        while !remaining.isEmpty {
            if insideThinkBlock {
                if let closeRange = remaining.range(of: Self.closeTag) {
                    let reasoning = String(remaining[..<closeRange.lowerBound])
                    append(reasoning, on: .reasoning, to: &emissions)
                    remaining.removeSubrange(
                        remaining.startIndex ..< closeRange.upperBound
                    )
                    insideThinkBlock = false
                    continue
                }

                let splitIndex = max(remaining.count - Self.carryLimit, 0)
                let safePrefix = String(remaining.prefix(splitIndex))
                carry = String(remaining.dropFirst(splitIndex))
                append(safePrefix, on: .reasoning, to: &emissions)
                break
            }

            if let openRange = remaining.range(of: Self.openTag) {
                let contentPrefix = String(remaining[..<openRange.lowerBound])
                append(contentPrefix, on: .content, to: &emissions)
                remaining.removeSubrange(
                    remaining.startIndex ..< openRange.upperBound
                )
                insideThinkBlock = true
                continue
            }

            let splitIndex = max(remaining.count - Self.carryLimit, 0)
            let safePrefix = String(remaining.prefix(splitIndex))
            carry = String(remaining.dropFirst(splitIndex))
            append(safePrefix, on: .content, to: &emissions)
            break
        }

        return emissions
    }

    mutating func finish() -> [Emission] {
        guard mode == .phiOnly else {
            defer { carry = "" }
            return carry.isEmpty ? [] : [.content(carry)]
        }

        defer {
            carry = ""
            insideThinkBlock = false
        }

        guard !carry.isEmpty else { return [] }
        let strippedCarry = carry
            .replacingOccurrences(of: Self.openTag, with: "")
            .replacingOccurrences(of: Self.closeTag, with: "")
        guard !strippedCarry.isEmpty else { return [] }
        return [insideThinkBlock ? .reasoning(strippedCarry) : .content(strippedCarry)]
    }

    private func append(_ value: String, on channel: Channel, to emissions: inout [Emission]) {
        guard !value.isEmpty else { return }
        if let last = emissions.last {
            switch (last, channel) {
            case let (.reasoning(existing), .reasoning):
                emissions[emissions.count - 1] = .reasoning(existing + value)
                return
            case let (.content(existing), .content):
                emissions[emissions.count - 1] = .content(existing + value)
                return
            default:
                break
            }
        }
        switch channel {
        case .reasoning:
            emissions.append(.reasoning(value))
        case .content:
            emissions.append(.content(value))
        }
    }
}
