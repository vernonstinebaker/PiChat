import Foundation

public struct ToolOutput: Sendable, Equatable {
    public var content: String
    public var isError: Bool
    public var details: JSONValue?

    public init(content: String, isError: Bool = false, details: JSONValue? = nil) {
        self.content = content
        self.isError = isError
        self.details = details
    }
}

public struct ToolUpdate: Sendable {
    public var content: String

    public init(content: String) {
        self.content = content
    }
}

private let defaultToolEffects: [String: ToolEffects] = [
    "read": [.read],
    "grep": [.read],
    "find": [.read],
    "ls": [.read],
    "write": [.write],
    "edit": [.write],
    "bash": [.process],
    "shell": [.process],
    "delegate_to_agent": [.read, .network]
]

public struct ToolScheduler: Sendable {
    public init() {}

    public func planBatches(_ calls: [ToolCall]) -> [[ToolCall]] {
        guard !calls.isEmpty else { return [] }

        var batches: [[ToolCall]] = []
        var currentBatch: [ToolCall] = []
        var currentEffects: ToolEffects = []

        for call in calls {
            let effects = toolEffects(for: call.name)
            if currentBatch.isEmpty {
                currentBatch.append(call)
                currentEffects = effects
            } else if currentEffects.compatible(with: effects) {
                currentBatch.append(call)
                currentEffects = currentEffects.union(effects)
            } else {
                batches.append(currentBatch)
                currentBatch = [call]
                currentEffects = effects
            }
        }

        if !currentBatch.isEmpty {
            batches.append(currentBatch)
        }

        return batches
    }

    private func toolEffects(for name: String) -> ToolEffects {
        let lower = name.lowercased()
        if let known = defaultToolEffects[lower] {
            return known
        }
        let writeTokens = ["write", "create", "delete", "update", "edit"]
        if writeTokens.contains(where: { lower.contains($0) }) {
            return [.write]
        }
        return [.read, .network]
    }
}
