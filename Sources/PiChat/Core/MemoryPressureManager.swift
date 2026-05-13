import Foundation

public enum MemoryPressureLevel: Comparable, Sendable {
    case normal
    case pressure
    case critical

    public static func < (lhs: MemoryPressureLevel, rhs: MemoryPressureLevel) -> Bool {
        let order: [MemoryPressureLevel] = [.normal, .pressure, .critical]
        return (order.firstIndex(of: lhs) ?? 0) < (order.firstIndex(of: rhs) ?? 0)
    }
}

public struct MemoryPressureManager: Sendable {
    public var level: MemoryPressureLevel

    public init(level: MemoryPressureLevel = .normal) {
        self.level = level
    }

    public mutating func adjust(for usedBytes: UInt64, totalBytes: UInt64) {
        guard totalBytes > 0 else {
            level = .normal
            return
        }
        let ratio = Double(usedBytes) / Double(totalBytes)
        switch ratio {
        case 0.9...:
            level = .critical
        case 0.7...:
            level = .pressure
        default:
            level = .normal
        }
    }
}
