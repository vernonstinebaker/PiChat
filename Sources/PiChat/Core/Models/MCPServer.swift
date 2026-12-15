import Foundation

public enum MCPTransportConfig: Codable, Sendable, Equatable {
    case http(url: String, headers: [String: String])
    case stdio(command: String, arguments: [String], environment: [String: String])

    private enum CodingKeys: String, CodingKey {
        case transport, url, headers, command, arguments, environment
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawTransport = try container.decodeIfPresent(String.self, forKey: .transport) ?? "httpSSE"
        switch rawTransport {
        case "httpSSE", "streamable_http", "streamableHTTP", "http":
            let url = try container.decodeIfPresent(String.self, forKey: .url) ?? ""
            let headers = try container.decodeIfPresent([String: String].self, forKey: .headers) ?? [:]
            self = .http(url: url, headers: headers)
        case "stdio":
            let command = try container.decodeIfPresent(String.self, forKey: .command) ?? ""
            let arguments = try container.decodeIfPresent([String].self, forKey: .arguments) ?? []
            let environment = try container.decodeIfPresent([String: String].self, forKey: .environment) ?? [:]
            self = .stdio(command: command, arguments: arguments, environment: environment)
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .transport,
                in: container,
                debugDescription: "Unsupported MCP transport: \(rawTransport)"
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .http(url, headers):
            try container.encode("httpSSE", forKey: .transport)
            try container.encode(url, forKey: .url)
            try container.encode(headers, forKey: .headers)
        case let .stdio(command, arguments, environment):
            try container.encode("stdio", forKey: .transport)
            try container.encode(command, forKey: .command)
            try container.encode(arguments, forKey: .arguments)
            try container.encode(environment, forKey: .environment)
        }
    }
}

public struct MCPServer: Identifiable, Codable, Sendable, Equatable {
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
    public var transportConfig: MCPTransportConfig
    public var enabled: Bool
    public var toolPrefix: String

    public init(
        id: String = UUID().uuidString,
        name: String = "",
        transportConfig: MCPTransportConfig = .stdio(command: "", arguments: [], environment: [:]),
        enabled: Bool = true,
        toolPrefix: String = ""
    ) {
        self.id = id
        self.name = name
        self.transportConfig = transportConfig
        self.enabled = enabled
        self.toolPrefix = toolPrefix
    }

    public init(
        id: String = UUID().uuidString,
        name: String = "",
        transport: Transport,
        enabled: Bool = true,
        url: String? = nil,
        headers: [String: String] = [:],
        command: String? = nil,
        arguments: [String] = [],
        environment: [String: String] = [:],
        toolPrefix: String = ""
    ) {
        let config: MCPTransportConfig = switch transport {
        case .httpSSE: .http(url: url ?? "", headers: headers)
        case .stdio: .stdio(command: command ?? "", arguments: arguments, environment: environment)
        }
        self.init(
            id: id,
            name: name,
            transportConfig: config,
            enabled: enabled,
            toolPrefix: toolPrefix
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, enabled, toolPrefix, transportConfig
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        toolPrefix = try container.decodeIfPresent(String.self, forKey: .toolPrefix) ?? ""
        if container.contains(.transportConfig) {
            transportConfig = try container.decode(MCPTransportConfig.self, forKey: .transportConfig)
        } else {
            transportConfig = try MCPTransportConfig(from: decoder)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(toolPrefix, forKey: .toolPrefix)
        try transportConfig.encode(to: encoder)
    }

    public static func sanitizedToolPrefix(_ name: String) -> String {
        let filtered = name.lowercased()
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")
            .filter { $0.isLetter || $0.isNumber || $0 == "_" }
        return filtered.isEmpty ? "mcp" : filtered
    }

    public var detailText: String {
        switch transportConfig {
        case let .http(url, _):
            return url
        case let .stdio(command, arguments, _):
            let args = arguments.joined(separator: " ")
            if command.isEmpty {
                return args
            }
            if args.isEmpty {
                return command
            }
            return "\(command) \(args)"
        }
    }
}

public struct MCPKeyValueEntry: Sendable, Equatable {
    public var key: String
    public var value: String

    public init(key: String, value: String) {
        self.key = key
        self.value = value
    }
}

public struct MCPKeyValueNormalizationResult: Sendable, Equatable {
    public var dictionary: [String: String]
    public var duplicateKeys: [String]

    public init(dictionary: [String: String], duplicateKeys: [String]) {
        self.dictionary = dictionary
        self.duplicateKeys = duplicateKeys
    }
}

public extension MCPServer {
    static func normalizedKeyValueDictionary(_ entries: [MCPKeyValueEntry]) -> MCPKeyValueNormalizationResult {
        var dictionary: [String: String] = [:]
        var duplicateKeys: [String] = []

        for entry in entries {
            let key = entry.key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }

            let value = entry.value.trimmingCharacters(in: .whitespacesAndNewlines)
            if dictionary[key] == nil {
                dictionary[key] = value
            } else if !duplicateKeys.contains(key) {
                duplicateKeys.append(key)
            }
        }

        return MCPKeyValueNormalizationResult(dictionary: dictionary, duplicateKeys: duplicateKeys)
    }
}
