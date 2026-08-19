import Foundation
import PiChat

enum LiveTestEndpointKind {
    case local
    case remote
    case deepseek
    case atlascloud
}

struct LiveTestEndpoint {
    let baseURL: URL
    let authToken: String?
}

private enum LiveTestConfiguration {
    static func endpoint(for kind: LiveTestEndpointKind) -> LiveTestEndpoint? {
        switch kind {
        case .local:
            localEndpoint()
        case .remote:
            remoteEndpoint()
        case .deepseek:
            deepseekEndpoint()
        case .atlascloud:
            atlascloudEndpoint()
        }
    }

    private static func localEndpoint() -> LiveTestEndpoint? {
        let defaultURL = environmentValue("PICHAT_LOCAL_TEST_SERVER")
            ?? environmentValue("PICHAT_TEST_SERVER")
            ?? "http://127.0.0.1:5801"

        guard let url = URL(string: defaultURL) else { return nil }
        return LiveTestEndpoint(baseURL: url, authToken: nil)
    }

    private static func remoteEndpoint() -> LiveTestEndpoint? {
        let token = environmentValue("PICHAT_REMOTE_TEST_AUTH_TOKEN")
            ?? environmentValue("PICHAT_OPENROUTER_API_KEY")
            ?? environmentValue("OPENROUTER_API_KEY")
            ?? githubCopilotOpenRouterAPIKey()
        let urlString = environmentValue("PICHAT_REMOTE_TEST_SERVER")
            ?? environmentValue("PICHAT_OPENROUTER_TEST_SERVER")

        if let urlString {
            guard let url = URL(string: urlString) else { return nil }
            return LiveTestEndpoint(baseURL: url, authToken: token)
        }

        guard let token else {
            return nil
        }

        let defaultURL = "https://openrouter.ai/api/v1"
        guard let url = URL(string: defaultURL) else { return nil }
        return LiveTestEndpoint(baseURL: url, authToken: token)
    }

    private static func deepseekEndpoint() -> LiveTestEndpoint? {
        let token = environmentValue("PICHAT_DEEPSEEK_API_KEY")
        let urlString = environmentValue("PICHAT_DEEPSEEK_TEST_SERVER")
            ?? "https://api.deepseek.com/v1"

        guard let url = URL(string: urlString) else { return nil }
        return LiveTestEndpoint(baseURL: url, authToken: token)
    }

    private static func atlascloudEndpoint() -> LiveTestEndpoint? {
        let token = environmentValue("PICHAT_ATLASCLOUD_API_KEY")
        let urlString = environmentValue("PICHAT_ATLASCLOUD_TEST_SERVER")
            ?? "https://api.atlascloud.ai/v1"

        guard let url = URL(string: urlString) else { return nil }
        return LiveTestEndpoint(baseURL: url, authToken: token)
    }

    private static func environmentValue(_ key: String) -> String? {
        let value = ProcessInfo.processInfo.environment[key]?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value, !value.isEmpty else { return nil }
        return value
    }

    private static func githubCopilotOpenRouterAPIKey() -> String? {
        let path = NSString(string: "~/.config/github-copilot/byok.json").expandingTildeInPath
        guard
            let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let token = object["OpenRouter-api-key"] as? String else
        {
            return nil
        }

        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

func liveTestEndpoint(_ kind: LiveTestEndpointKind) -> LiveTestEndpoint? {
    LiveTestConfiguration.endpoint(for: kind)
}

func liveEndpointKind(for modelID: String) -> LiveTestEndpointKind {
    let deepSeekPrefixes = [
        "DeepSeek/"
    ]
    if deepSeekPrefixes.contains(where: { modelID.hasPrefix($0) }) {
        return .deepseek
    }

    let atlasCloudPrefixes = [
        "AtlasCloud/"
    ]
    if atlasCloudPrefixes.contains(where: { modelID.hasPrefix($0) }) {
        return .atlascloud
    }

    let localProxyPrefixes: [String] = [
        "AtomicChat/", "lmstudio-community/", "mlx-community/", "prism-ml/",
        "Openrouter/", "infini-ai/", "z.AI/",
        "OpenCode Go/", "Nvidia/", "Xiaomi MiMo/"
    ]
    return localProxyPrefixes.contains { modelID.hasPrefix($0) } ? .local : .remote
}

func liveModelIDForAPI(_ modelID: String) -> String {
    let stripPrefixes = ["DeepSeek/", "AtlasCloud/"]
    for prefix in stripPrefixes where modelID.hasPrefix(prefix) {
        return String(modelID.dropFirst(prefix.count))
    }
    return modelID
}

func liveTestWorkingDirectory() -> String {
    if
        let configured = ProcessInfo.processInfo.environment["PICHAT_TEST_WORKING_DIR"]?
            .trimmingCharacters(in: .whitespacesAndNewlines), !configured.isEmpty
    {
        return configured
    }

    return FileManager.default.currentDirectoryPath
}

func liveOpenAIProvider(
    modelID: String,
    endpointKind: LiveTestEndpointKind,
    name: String = "live-test",
    api: String = "openai-completions",
    timeoutIntervalForRequest: TimeInterval? = nil,
    timeoutIntervalForResource: TimeInterval? = nil
) throws -> OpenAIProvider {
    guard let endpoint = liveTestEndpoint(endpointKind) else {
        throw URLError(.badURL)
    }

    return OpenAIProvider(
        name: name,
        modelID: liveModelIDForAPI(modelID),
        baseURL: endpoint.baseURL,
        authToken: endpoint.authToken,
        timeoutIntervalForRequest: timeoutIntervalForRequest,
        timeoutIntervalForResource: timeoutIntervalForResource
    )
}

/// Stream a chat completion via `OpenAIProvider` and accumulate content + reasoning deltas.
/// Replaces the old pattern of `liveLLMProvider()` + `ChatCompletionRequest` + `ChatStreamChunk`.
func liveStreamChat(
    modelID: String,
    endpointKind: LiveTestEndpointKind = .local,
    messages: [Message],
    maxTokens: Int? = nil,
    thinkingEnabled: Bool = false,
    timeoutIntervalForRequest: TimeInterval? = nil
) async throws -> (content: String, reasoning: String) {
    let provider = try liveOpenAIProvider(
        modelID: modelID,
        endpointKind: endpointKind,
        timeoutIntervalForRequest: timeoutIntervalForRequest
    )
    var content = ""
    var reasoning = ""
    for try await event in provider.stream(
        model: liveModelIDForAPI(modelID),
        messages: messages,
        tools: [],
        options: StreamOptions(
            maxTokens: maxTokens,
            thinkingEnabled: thinkingEnabled
        )
    ) {
        switch event {
        case let .textDelta(text): content += text
        case let .thinkingDelta(text): reasoning += text
        default: break
        }
    }
    return (content, reasoning)
}

func liveFetchModelIDs(from kind: LiveTestEndpointKind) async throws -> [String] {
    guard let endpoint = liveTestEndpoint(kind) else {
        return []
    }

    var lastError: Error?
    var fetchedIDs: [String] = []
    var seenIDs = Set<String>()
    var sawSuccessfulResponse = false
    for url in liveModelURLCandidates(for: endpoint.baseURL) {
        do {
            let (data, response) = try await URLSession.shared.data(for: liveAuthorizedRequest(
                url: url,
                authToken: endpoint.authToken
            ))
            guard
                let httpResponse = response as? HTTPURLResponse,
                (200 ... 299).contains(httpResponse.statusCode) else
            {
                continue
            }
            sawSuccessfulResponse = true
            for id in try decodeModelIDs(from: data) where seenIDs.insert(id).inserted {
                fetchedIDs.append(id)
            }
        } catch {
            lastError = error
        }
    }

    if sawSuccessfulResponse {
        return fetchedIDs
    }
    throw lastError ?? URLError(.badServerResponse)
}

private func liveModelURLCandidates(for baseURL: URL) -> [URL] {
    var candidates = [baseURL.appendingPathComponent("models")]

    if !baseURL.path.hasSuffix("/v1") {
        candidates.append(baseURL.appendingPathComponent("v1").appendingPathComponent("models"))
    }

    var seen = Set<String>()
    return candidates.filter { seen.insert($0.absoluteString).inserted }
}

func liveAuthorizedRequest(url: URL, authToken: String?) -> URLRequest {
    var request = URLRequest(url: url)
    if let authToken, !authToken.isEmpty {
        request.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
    }
    return request
}

private func decodeModelIDs(from data: Data) throws -> [String] {
    struct Response: Decodable {
        let data: [Model]?
        let models: [Model]?
    }

    struct Model: Decodable {
        let id: String
    }

    let response = try JSONDecoder().decode(Response.self, from: data)
    return (response.data ?? response.models ?? []).map(\.id)
}
