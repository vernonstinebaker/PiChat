import Foundation

struct AccumulatedToolCall {
    var id: String
    var name: String
    var argumentsJSON: String
}

struct ToolCallAccumulator {
    private var calls: [String: AccumulatedToolCall] = [:]
    private var orderedKeys: [String] = []
    private var lastIndex = 0

    init() {}

    mutating func update(from delta: ToolCallDelta) {
        let index = delta.index ?? lastIndex
        lastIndex = index
        let key = "i:\(index)"
        if var call = calls[key] {
            if let id = delta.id, !id.isEmpty, call.id.isEmpty {
                call.id = id
            }
            if let name = delta.function?.name, !name.isEmpty, call.name.isEmpty {
                call.name = name
            }
            if let args = delta.function?.arguments {
                call.argumentsJSON += args
            }
            calls[key] = call
        } else {
            orderedKeys.append(key)
            calls[key] = AccumulatedToolCall(
                id: delta.id ?? "",
                name: delta.function?.name ?? "",
                argumentsJSON: delta.function?.arguments ?? ""
            )
        }
    }

    func finalize() -> [AccumulatedToolCall] {
        orderedKeys.compactMap { key in
            guard let call = calls[key], !call.name.isEmpty else { return nil }
            return call
        }
    }
}
