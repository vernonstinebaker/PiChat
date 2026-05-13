import Foundation

public struct ToolEffects: OptionSet, Sendable {
    public var rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    public static let read = ToolEffects(rawValue: 1 << 0)
    public static let write = ToolEffects(rawValue: 1 << 1)
    public static let network = ToolEffects(rawValue: 1 << 2)
    public static let process = ToolEffects(rawValue: 1 << 3)

    public var parallelSafe: Bool {
        !isEmpty && !contains(.write) && !contains(.process)
    }

    public func compatible(with other: ToolEffects) -> Bool {
        parallelSafe && other.parallelSafe
    }
}
