import Foundation

struct AccumulatedToolCall: Sendable {
    var id: String
    var name: String
    var argumentsJSON: String

    init(id: String, name: String, argumentsJSON: String) {
        self.id = id
        self.name = name
        self.argumentsJSON = argumentsJSON
    }
}

struct ToolCallAccumulator: Sendable {
    private var calls: [String: AccumulatedToolCall] = [:]
    private var orderedIds: [String] = []

    init() {}

    mutating func update(from delta: ToolCallDelta) {
        let key = delta.id ?? ""
        if var call = calls[key] {
            if let name = delta.function?.name, !name.isEmpty, call.name.isEmpty { call.name = name }
            if let args = delta.function?.arguments { call.argumentsJSON += args }
            calls[key] = call
        } else {
            orderedIds.append(key)
            calls[key] = AccumulatedToolCall(
                id: delta.id ?? "",
                name: delta.function?.name ?? "",
                argumentsJSON: delta.function?.arguments ?? ""
            )
        }
    }

    func finalize() -> [AccumulatedToolCall] {
        orderedIds.compactMap { calls[$0] }
    }
}
