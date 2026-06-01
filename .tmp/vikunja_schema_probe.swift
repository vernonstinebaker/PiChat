import Foundation
import PIChat

private struct EncodedTool: Codable {
    let name: String
    let description: String
    let inputSchema: [String: JSONValue]
}

@main
struct VikunjaSchemaProbe {
    static func main() async {
        let client = MCPClient(
            command: "/Users/vds/bin/vikunja-mcp",
            environment: [
                "VIKUNJA_URL": "https://plan.agility.plus",
                "VIKUNJA_TOKEN": "tk_65e65a4509701adc08ece26354784816b6f3eda4"
            ]
        )

        do {
            let tools = try await client.fetchTools()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let payload = tools.map { tool in
                EncodedTool(
                    name: tool.name,
                    description: tool.description,
                    inputSchema: tool.inputSchema
                )
            }
            let data = try encoder.encode(payload)
            print(String(data: data, encoding: .utf8) ?? "")
        } catch {
            fputs("probe failed: \(error)\n", stderr)
            exit(1)
        }
    }
}
