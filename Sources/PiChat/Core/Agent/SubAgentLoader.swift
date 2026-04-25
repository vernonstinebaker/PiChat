import Foundation

public struct SubAgentDefinition: Sendable, Equatable {
    public let name: String
    public let description: String
    public let systemPrompt: String
    public let tools: [String]

    public init(name: String, description: String, systemPrompt: String = "", tools: [String] = []) {
        self.name = name
        self.description = description
        self.systemPrompt = systemPrompt.isEmpty ? "You are the \(name) sub-agent. \(description)" : systemPrompt
        self.tools = tools
    }
}

public enum SubAgentLoader {
    public static func parse(_ markdown: String) -> [SubAgentDefinition] {
        var agents: [SubAgentDefinition] = []
        let lines = markdown.components(separatedBy: "\n")
        var i = 0

        while i < lines.count {
            let line = lines[i].trimmingCharacters(in: .whitespaces)

            if line.hasPrefix("### ") {
                let name = String(line.dropFirst(4)).trimmingCharacters(in: .whitespaces)
                var description = ""
                var tools: [String] = []
                i += 1

                while i < lines.count {
                    let nextLine = lines[i].trimmingCharacters(in: .whitespaces)
                    if nextLine.hasPrefix("### ") || nextLine.hasPrefix("## ") || nextLine.hasPrefix("# ") {
                        break
                    }
                    if nextLine.hasPrefix("Tools:") {
                        let toolsStr = nextLine.replacingOccurrences(of: "Tools:", with: "")
                        tools = toolsStr.split(separator: ",").map {
                            $0.trimmingCharacters(in: .whitespaces)
                        }
                    } else if !nextLine.isEmpty {
                        if description.isEmpty {
                            description = nextLine
                        } else {
                            description += " " + nextLine
                        }
                    }
                    i += 1
                }

                if !name.isEmpty, !description.isEmpty {
                    agents.append(SubAgentDefinition(
                        name: name,
                        description: description,
                        tools: tools
                    ))
                }
                continue
            }
            i += 1
        }

        return agents
    }

    public static func buildDelegationPrompt(agents: [SubAgentDefinition]) -> String {
        guard !agents.isEmpty else { return "" }

        var prompt = "You have access to sub-agents. You can delegate tasks to them:\n\n"
        for agent in agents {
            prompt += "## \(agent.name)\n"
            prompt += "\(agent.description)\n"
            prompt += "System prompt: \(agent.systemPrompt)\n"
            let toolsStr = agent.tools.joined(separator: ", ")
            prompt += "Available tools: \(toolsStr)\n\n"
        }
        prompt += "To delegate, simply describe the task the sub-agent should perform. "
        prompt += "The sub-agent will work autonomously and return results.\n"

        return prompt
    }
}
