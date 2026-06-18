import Foundation
@testable import PiChat
import Testing

struct LatencyTests {
    @Test func `latency default values`() {
        let latency = TurnLatency()
        #expect(latency.totalMS == 0)
        #expect(latency.providerStreamingMS == 0)
        #expect(latency.toolExecutionMS == 0)
        #expect(latency.persistenceMS == 0)
    }

    @Test func `latency custom values`() {
        let latency = TurnLatency(
            totalMS: 1000,
            providerStreamingMS: 500,
            toolExecutionMS: 300,
            persistenceMS: 200
        )
        #expect(latency.totalMS == 1000)
        #expect(latency.providerStreamingMS == 500)
    }

    @Test func `tracker records and reports`() {
        var tracker = LatencyTracker()
        tracker.record(component: "provider", durationMS: 100)
        tracker.record(component: "provider", durationMS: 200)
        tracker.record(component: "tool", durationMS: 50)

        #expect(tracker.p50(component: "provider") == 200)
        #expect(tracker.p50(component: "tool") == 50)
    }

    @Test func `tracker empty component`() {
        let tracker = LatencyTracker()
        #expect(tracker.p50(component: "nonexistent") == 0)
    }

    @Test func `latency equality`() {
        let a = TurnLatency(totalMS: 100, providerStreamingMS: 50, toolExecutionMS: 30, persistenceMS: 20)
        let b = TurnLatency(totalMS: 100, providerStreamingMS: 50, toolExecutionMS: 30, persistenceMS: 20)
        let c = TurnLatency(totalMS: 200, providerStreamingMS: 50, toolExecutionMS: 30, persistenceMS: 20)
        #expect(a == b)
        #expect(a != c)
    }

    @Test func `latency codable`() throws {
        let original = TurnLatency(totalMS: 500, providerStreamingMS: 200, toolExecutionMS: 200, persistenceMS: 100)
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(TurnLatency.self, from: data)
        #expect(original == decoded)
    }
}

struct MemoryPressureTests {
    @Test func `memory pressure normal`() {
        var manager = MemoryPressureManager()
        manager.adjust(for: 500_000_000, totalBytes: 8_000_000_000)
        #expect(manager.level == .normal)
    }

    @Test func `memory pressure pressure`() {
        var manager = MemoryPressureManager()
        manager.adjust(for: 6_000_000_000, totalBytes: 8_000_000_000)
        #expect(manager.level == .pressure)
    }

    @Test func `memory pressure critical`() {
        var manager = MemoryPressureManager()
        manager.adjust(for: 7_500_000_000, totalBytes: 8_000_000_000)
        #expect(manager.level == .critical)
    }

    @Test func `memory pressure comparison`() {
        #expect(MemoryPressureLevel.normal < .pressure)
        #expect(MemoryPressureLevel.pressure < .critical)
        #expect(MemoryPressureLevel.normal < .critical)
    }

    @Test func `memory pressure zero total`() {
        var manager = MemoryPressureManager()
        manager.adjust(for: 100, totalBytes: 0)
        #expect(manager.level == .normal)
    }
}
