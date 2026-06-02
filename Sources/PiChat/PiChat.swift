/// PiChat — AI assistant runtime and OpenClaw-compatible agent framework.
///
/// This module provides the core types and protocols used by the PiChat
/// AI assistant: Provider abstraction, Tool execution, Agent orchestration,
/// Session management, MCP integration, and security primitives.
///
/// ## Architecture
/// - Providers (`Provider` protocol) abstract AI model interaction
/// - Tools (`Tool` protocol) implement agent capabilities
/// - Agent orchestrates the tool-call loop with streaming responses
/// - Sessions manage conversation state and persistence
/// - Security provides sandbox, pairing, and credential management
///
/// ## Key Types
/// - ``OpenAIProvider`` — canonical provider implementation
/// - ``Agent`` — tool-call orchestration loop
/// - ``AgentSession`` — session state and persistence
/// - ``ProviderProfile`` — provider configuration model
/// - ``SSESession`` — SSE streaming transport
/// - ``ToolCallAccumulator`` — streaming tool call reconstruction
public enum PiChat {}
