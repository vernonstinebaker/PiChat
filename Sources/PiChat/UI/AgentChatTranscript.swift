import PiChat
import SwiftUI

struct AgentChatTranscript: View {
    let viewModel: AgentViewModel?
    let frozenRuns: [AgentTimelineRun]
    let mode: AgentConversationMode
    let onRefreshFrozenRuns: () -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                AgentChatTranscriptContent(
                    viewModel: viewModel,
                    frozenRuns: frozenRuns,
                    mode: mode
                )
                .padding(.horizontal, 24)
                .padding(.top, 28)
                .padding(.bottom, 24)
                .frame(maxWidth: 900)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: viewModel?.messages.count ?? 0) { _, _ in
                handleMessageCountChange(proxy: proxy)
            }
            .onChange(of: viewModel?.recentLoopObservations.count ?? 0) { _, _ in
                onRefreshFrozenRuns()
            }
            .onChange(of: viewModel?.isStreaming ?? false) { _, isStreaming in
                handleStreamingChange(isStreaming, proxy: proxy)
            }
        }
    }

    private func handleMessageCountChange(proxy: ScrollViewProxy) {
        onRefreshFrozenRuns()
        withAnimation { proxy.scrollTo("streaming", anchor: .bottom) }
    }

    private func handleStreamingChange(_ isStreaming: Bool, proxy: ScrollViewProxy) {
        onRefreshFrozenRuns()
        if isStreaming {
            proxy.scrollTo("streaming", anchor: .bottom)
        } else {
            withAnimation { proxy.scrollTo("streaming", anchor: .bottom) }
        }
    }
}

struct AgentChatTranscriptContent: View {
    let viewModel: AgentViewModel?
    let frozenRuns: [AgentTimelineRun]
    let mode: AgentConversationMode

    var body: some View {
        LazyVStack(spacing: 20) {
            if let vm = viewModel {
                if isEmptyTranscript(vm) {
                    AgentChatEmptyState()
                }
                if mode == .agent {
                    AgentTimelineRunList(runs: frozenRuns, isStreaming: vm.isStreaming)
                } else {
                    AgentMessageList(vm: vm)
                }
                if vm.isStreaming {
                    AgentLiveAssistantFooter(vm: vm)
                }
            } else {
                AgentChatEmptyState()
            }
            Color.clear
                .frame(height: 1)
                .id("streaming")
        }
    }

    private func isEmptyTranscript(_ vm: AgentViewModel) -> Bool {
        let visibleMessages = ChatTranscriptLayout.frozenMessages(
            vm.messages,
            isStreaming: vm.isStreaming,
            streamingID: vm.streamingMessageID
        )
        return visibleMessages.isEmpty && !vm.isStreaming
    }
}

struct AgentChatEmptyState: View {
    var body: some View {
        ContentUnavailableView(
            "Start a Conversation",
            systemImage: "bubble.left.and.bubble.right",
            description: Text("Send a message to begin")
        )
        .padding(.vertical, 90)
    }
}

struct AgentTimelineRunList: View {
    let runs: [AgentTimelineRun]
    let isStreaming: Bool

    var body: some View {
        ForEach(Array(runs.enumerated()), id: \.element.id) { runIndex, run in
            TimelineRunView(
                run: run,
                isMostRecentRun: runIndex == runs.indices.last && !isStreaming
            )
            .id(run.id)
        }
    }
}

struct AgentMessageList: View {
    let vm: AgentViewModel

    var body: some View {
        let visibleMessages = ChatTranscriptLayout.frozenMessages(
            vm.messages,
            isStreaming: vm.isStreaming,
            streamingID: vm.streamingMessageID
        )
        ForEach(visibleMessages) { message in
            MessageBubble(message: message)
                .id(message.id)
        }
    }
}

struct AgentLiveAssistantFooter: View {
    let vm: AgentViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !vm.liveThinking.isEmpty {
                ThinkingBubble(
                    content: vm.liveThinking,
                    copyText: vm.liveThinking,
                    collapsible: !vm.liveResponse.isEmpty
                )
            }
            if !vm.liveResponse.isEmpty {
                AssistantTextBubble(text: vm.liveResponse, isLive: true)
            }
            if let tool = vm.currentToolName {
                Label(tool, systemImage: "wrench.and.screwdriver")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
