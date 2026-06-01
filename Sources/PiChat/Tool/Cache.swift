import Foundation

public actor ToolOutputCache {
    private var cache: [String: ToolOutput] = [:]
    private var order: [String] = []
    private let maxEntries: Int

    public init(maxEntries: Int = 128) {
        self.maxEntries = maxEntries
    }

    public func get(key: String) -> ToolOutput? {
        guard let value = cache[key] else { return nil }
        if let idx = order.firstIndex(of: key) {
            order.remove(at: idx)
            order.append(key)
        }
        return value
    }

    public func set(key: String, output: ToolOutput) {
        if cache[key] == nil, cache.count >= maxEntries {
            let oldest = order.removeFirst()
            cache.removeValue(forKey: oldest)
        }
        cache[key] = output
        if let idx = order.firstIndex(of: key) {
            order.remove(at: idx)
        }
        order.append(key)
    }

    public func clear() {
        cache.removeAll()
        order.removeAll()
    }

    public func allKeys() -> [String] {
        Array(order)
    }
}
