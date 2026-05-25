import Foundation

public struct MCPServer: Identifiable, Codable, Sendable {
    public enum Transport: String, Codable, CaseIterable, Sendable {
        case httpSSE
        case stdio

        public init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            let rawValue = try container.decode(String.self)
            switch rawValue {
            case "httpSSE", "streamable_http", "streamableHTTP", "http":
                self = .httpSSE
            case "stdio":
                self = .stdio
            default:
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Unsupported MCP transport: \(rawValue)"
                )
            }
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(rawValue)
        }
    }

    public var id: String
    public var name: String
    public var transport: Transport
    public var enabled: Bool
    // HTTP transport
    public var url: String?
    public var headers: [String: String]
    // stdio transport
    public var command: String?
    public var arguments: [String]
    public var environment: [String: String]
    /// common
    public var toolPrefix: String

    public init(
        id: String = UUID().uuidString,
        name: String = "",
        transport: Transport = .stdio,
        enabled: Bool = true,
        url: String? = nil,
        headers: [String: String] = [:],
        command: String? = nil,
        arguments: [String] = [],
        environment: [String: String] = [:],
        toolPrefix: String = ""
    ) {
        self.id = id
        self.name = name
        self.transport = transport
        self.enabled = enabled
        self.url = url
        self.headers = headers
        self.command = command
        self.arguments = arguments
        self.environment = environment
        self.toolPrefix = toolPrefix
    }

    // MARK: - Backward-compatible decoder

    private enum CodingKeys: String, CodingKey {
        case id, name, transport, enabled
        case url, headers
        case command, arguments, environment
        case toolPrefix
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        // Legacy data may not have transport; default to httpSSE when url is present
        transport = try c.decodeIfPresent(Transport.self, forKey: .transport) ?? .httpSSE
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        // url was previously a non-optional String; decodeIfPresent handles both
        url = try c.decodeIfPresent(String.self, forKey: .url)
        headers = try c.decodeIfPresent([String: String].self, forKey: .headers) ?? [:]
        command = try c.decodeIfPresent(String.self, forKey: .command)
        arguments = try c.decodeIfPresent([String].self, forKey: .arguments) ?? []
        environment = try c.decodeIfPresent([String: String].self, forKey: .environment) ?? [:]
        toolPrefix = try c.decodeIfPresent(String.self, forKey: .toolPrefix) ?? ""
    }

    // MARK: - Helpers

    public static func sanitizedToolPrefix(_ name: String) -> String {
        let filtered = name.lowercased()
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")
            .filter { $0.isLetter || $0.isNumber || $0 == "_" }
        return filtered.isEmpty ? "mcp" : filtered
    }

    public var detailText: String {
        switch transport {
        case .stdio:
            let cmd = command ?? ""
            let args = arguments.joined(separator: " ")
            if cmd.isEmpty { return args }
            if args.isEmpty { return cmd }
            return "\(cmd) \(args)"
        case .httpSSE:
            return url ?? ""
        }
    }
}
