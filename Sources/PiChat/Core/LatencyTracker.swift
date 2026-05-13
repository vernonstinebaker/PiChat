import Foundation

public struct TurnLatency: Codable, Sendable, Equatable {
    public var totalMS: Int64
    public var providerStreamingMS: Int64
    public var toolExecutionMS: Int64
    public var persistenceMS: Int64

    public init(
        totalMS: Int64 = 0,
        providerStreamingMS: Int64 = 0,
        toolExecutionMS: Int64 = 0,
        persistenceMS: Int64 = 0
    ) {
        self.totalMS = totalMS
        self.providerStreamingMS = providerStreamingMS
        self.toolExecutionMS = toolExecutionMS
        self.persistenceMS = persistenceMS
    }
}

public struct LatencyTracker: Sendable {
    private var measurements: [String: [Int64]] = [:]

    public init() {}

    public mutating func record(component: String, durationMS: Int64) {
        measurements[component, default: []].append(durationMS)
    }

    public func percentile(component: String, p: Double) -> Int64 {
        guard let values = measurements[component], !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let index = Int((Double(sorted.count - 1) * p).rounded())
        return sorted[max(0, min(index, sorted.count - 1))]
    }

    public func p50(component: String) -> Int64 {
        percentile(component: component, p: 0.5)
    }

    public func p95(component: String) -> Int64 {
        percentile(component: component, p: 0.95)
    }

    public func p99(component: String) -> Int64 {
        percentile(component: component, p: 0.99)
    }

    public var allComponents: [String: [Int64]] {
        measurements
    }
}
