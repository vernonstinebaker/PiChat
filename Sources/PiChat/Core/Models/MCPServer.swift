import Foundation

public struct MCPServer: Identifiable, Codable, Sendable {
    public enum Transport: String, Codable, CaseIterable, Sendable {
        case httpSSE
        case stdio
    }

    public var id: String
    public var name: String
    public var url: String
    public var transport: Transport
    public var enabled: Bool

    public init(
        id: String = UUID().uuidString,
        name: String = "",
        url: String = "",
        transport: Transport = .httpSSE,
        enabled: Bool = true
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.transport = transport
        self.enabled = enabled
    }
}
