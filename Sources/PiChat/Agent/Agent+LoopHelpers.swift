import Foundation

extension Agent {
    func checkSoftHandoff(
        turnIndex: Int,
        didSendSoftHandoff: Bool
    ) -> Bool {
        guard
            !didSendSoftHandoff,
            config.maxToolIterations >= config.softHandoffMinCap else
        {
            return didSendSoftHandoff
        }
        let threshold = Int(Double(config.maxToolIterations) * config.softHandoffThreshold)
        guard turnIndex >= threshold, turnIndex < config.maxToolIterations else {
            return didSendSoftHandoff
        }
        let text = "Note: You have used \(turnIndex) of "
            + "\(config.maxToolIterations) tool call turns.  "
            + "If you have enough information, please provide "
            + "your final answer now rather than making additional "
            + "tool calls."
        let handoff = Message(
            role: .user,
            content: [.text(TextContent(text: text))]
        )
        queue.pushSteering(handoff)
        return true
    }

    func prepareRequestMessages() -> [Message] {
        let needsSystemPrompt = !messages.contains(where: { $0.role == .system })
            && config.systemPrompt?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        if needsSystemPrompt, let systemPrompt = config.systemPrompt {
            var msgs = messages
            msgs.insert(
                Message(role: .system, content: [.text(TextContent(text: systemPrompt))]),
                at: 0
            )
            return msgs
        }
        return messages
    }

    func trimMessagesIfNeeded() {
        guard messages.count > MAX_AGENT_MESSAGES else { return }
        let excess = messages.count - MAX_AGENT_MESSAGES
        var removed = 0
        var index = 0
        while removed < excess, index < messages.count {
            if messages[index].role != .system {
                messages.remove(at: index)
                removed += 1
            } else {
                index += 1
            }
        }
    }

    func stripImagesFromHistory() {
        for index in messages.indices {
            var newContent: [MessageContent] = []
            var hadImage = false
            for block in messages[index].content {
                switch block {
                case .image:
                    hadImage = true
                case .text, .thinking, .toolCall:
                    newContent.append(block)
                }
            }
            if hadImage {
                let omitted = TextContent(text: "[Image attachment omitted: model does not support vision]")
                newContent.append(.text(omitted))
                messages[index].content = newContent
            }
        }
    }
}
