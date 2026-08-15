import Foundation

public struct ToolLoopObservation: Sendable, Equatable {
    public enum Level: String, Sendable {
        case warn
        case veto
        case breaker
    }

    public let level: Level
    public let tool: String
    public let count: Int
    public let warningKey: String
}

/// Tracks consecutive identical tool calls across turns and produces graduated
/// signals: warn (steer the model), veto (refuse the call), breaker (end the
/// run gracefully). Replaces the previous hard-stop duplicate-signature guard.
public struct ToolLoopTracker: Sendable {
    private let warnThreshold: Int
    private let vetoThreshold: Int
    private let breakerVetoStreak: Int

    private var consecutiveCounts: [String: Int] = [:]
    private var vetoStreaks: [String: Int] = [:]
    private var emittedWarnings: Set<String> = []

    public init(warnThreshold: Int = 2, vetoThreshold: Int = 3, breakerVetoStreak: Int = 2) {
        self.warnThreshold = warnThreshold
        self.vetoThreshold = vetoThreshold
        self.breakerVetoStreak = max(1, breakerVetoStreak)
    }

    public mutating func observe(calls: [ToolCall]) -> [ToolLoopObservation] {
        // Distinct signatures count once per turn: a model legitimately
        // parallelizing identical calls in one batch is not looping. The
        // streak measures consecutive turns in which a signature reappears.
        let keys = Set(calls.map(Self.signatureKey))
        for key in keys {
            consecutiveCounts[key, default: 0] += 1
        }
        if !keys.isEmpty {
            consecutiveCounts = consecutiveCounts.filter { keys.contains($0.key) }
        }

        return calls.compactMap { call in
            let key = Self.signatureKey(call)
            guard let count = consecutiveCounts[key], count > 1 else { return nil }
            let warningKey = Self.warningKey(for: call)
            if vetoThreshold > 1, count >= vetoThreshold {
                return ToolLoopObservation(level: .veto, tool: call.name, count: count, warningKey: warningKey)
            }
            if warnThreshold > 1, count >= warnThreshold {
                return ToolLoopObservation(level: .warn, tool: call.name, count: count, warningKey: warningKey)
            }
            return nil
        }
    }

    public mutating func recordExecuted(_ call: ToolCall) {
        vetoStreaks.removeValue(forKey: Self.signatureKey(call))
    }

    /// Registers a refused call. Returns a breaker observation when this veto
    /// reaches `breakerVetoStreak` for the same signature.
    public mutating func recordVetoed(_ call: ToolCall) -> ToolLoopObservation? {
        let key = Self.signatureKey(call)
        let streak = vetoStreaks[key, default: 0] + 1
        vetoStreaks[key] = streak
        guard streak >= breakerVetoStreak else { return nil }
        vetoStreaks.removeValue(forKey: key)
        return ToolLoopObservation(
            level: .breaker,
            tool: call.name,
            count: streak,
            warningKey: Self.warningKey(for: call)
        )
    }

    public mutating func shouldEmitWarning(key: String, count: Int) -> Bool {
        let dedupKey = "\(key)#\(count)"
        guard !emittedWarnings.contains(dedupKey) else { return false }
        emittedWarnings.insert(dedupKey)
        return true
    }

    static func signatureKey(_ call: ToolCall) -> String {
        "\(call.name)\u{1F}\(call.argumentsJSON)"
    }

    static func warningKey(for call: ToolCall) -> String {
        "\(call.name)|\(call.argumentsJSON)"
    }
}
