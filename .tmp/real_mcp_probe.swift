import Foundation
import PIChat

struct ReferenceConfig: Decodable {
    let mcpServers: [ReferenceServer]

    private enum CodingKeys: String, CodingKey {
        case mcpServers = "mcp_servers"
    }
}

struct ReferenceServer: Decodable {
    let name: String
    let transport: String
    let enabled: Bool
    let url: String?
    let headers: [String: String]
    let command: String?
    let arguments: [String]
    let environment: [String: String]

    func makeClient() -> MCPClient? {
        guard enabled else { return nil }
        if transport == "stdio" {
            guard let command else { return nil }
            return MCPClient(command: command, arguments: arguments, environment: environment)
        }
        guard let url, let parsedURL = URL(string: url) else { return nil }
        return MCPClient(url: parsedURL, headers: headers)
    }
}

@main
struct RealMCPProbe {
    static func main() async {
        let path = NSString(string: "~/.llmserverplus/config.json").expandingTildeInPath
        do {
            let data = try Data(contentsOf: URL(fileURLWithPath: path))
            let config = try JSONDecoder().decode(ReferenceConfig.self, from: data)
            let serverName = CommandLine.arguments.dropFirst().first ?? ""
            guard let server = config.mcpServers.first(where: { $0.name == serverName }) else {
                fputs("unknown server: \(serverName)\n", stderr)
                exit(2)
            }

            guard let client = server.makeClient() else {
                print("\(server.name): invalid-config tools=0")
                return
            }

            let tools = try await client.fetchTools()
            print("\(server.name): healthy tools=\(tools.count)")
        } catch {
            fputs("probe failed: \(error)\n", stderr)
            exit(1)
        }
    }
}
