import Foundation

extension MCPClient {
    func httpRPC(
        url: URL,
        headers: [String: String],
        method: String,
        params: JSONValue,
        id: Int
    ) async throws -> JSONValue {
        let body: JSONValue = .object([
            "jsonrpc": .string("2.0"),
            "id": .int(id),
            "method": .string(method),
            "params": params
        ])
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let data = try encoder.encode(body)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout(for: method)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        applyHTTPHeaders(headers, to: &request)
        if let sessionID = currentHTTPSessionID(), !sessionID.isEmpty {
            request.setValue(sessionID, forHTTPHeaderField: "mcp-session-id")
        }
        request.httpBody = data

        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw MCPClientError.invalidResponse
        }
        if let sessionID = http.value(forHTTPHeaderField: "mcp-session-id"), !sessionID.isEmpty {
            storeHTTPSessionID(sessionID)
        }
        guard (200 ... 299).contains(http.statusCode) else {
            throw MCPClientError.httpError(http.statusCode)
        }

        let contentType = http.value(forHTTPHeaderField: "Content-Type") ?? ""
        if contentType.contains("text/event-stream") {
            return try await parseSSEResult(from: bytes)
        }

        let responseData = try await collectBytes(from: bytes)
        let decoded = try JSONDecoder().decode(JSONRPCResponse.self, from: responseData)
        if let err = decoded.error {
            throw MCPClientError.rpcError(err.code, err.message)
        }
        return decoded.result ?? .null
    }

    func timeout(for method: String) -> TimeInterval {
        method == "tools/call" ? 120 : httpRequestTimeout
    }

    func httpNotification(
        url: URL,
        headers: [String: String],
        method: String
    ) async throws {
        let body: JSONValue = .object([
            "jsonrpc": .string("2.0"),
            "method": .string(method)
        ])
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let data = try encoder.encode(body)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = httpRequestTimeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue(method, forHTTPHeaderField: "X-MCP-Notification")
        applyHTTPHeaders(headers, to: &request)
        if let sessionID = currentHTTPSessionID(), !sessionID.isEmpty {
            request.setValue(sessionID, forHTTPHeaderField: "mcp-session-id")
        }
        request.httpBody = data
        _ = try await session.data(for: request)
    }

    func applyHTTPHeaders(_ headers: [String: String], to request: inout URLRequest) {
        for (field, value) in headers where !field.isEmpty {
            request.setValue(value, forHTTPHeaderField: field)
        }
    }

    func collectBytes(from bytes: URLSession.AsyncBytes) async throws -> Data {
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
        }
        return data
    }

    func parseSSEResult(from bytes: URLSession.AsyncBytes) async throws -> JSONValue {
        var currentData = ""
        for try await rawLine in bytes.lines {
            let line = rawLine.trimmingCharacters(in: .newlines)
            if line.isEmpty {
                if
                    let jsonData = currentData.data(using: .utf8),
                    let decoded = try? JSONDecoder().decode(JSONRPCResponse.self, from: jsonData)
                {
                    if let err = decoded.error {
                        throw MCPClientError.rpcError(err.code, err.message)
                    }
                    return decoded.result ?? .null
                }
                currentData = ""
                continue
            }

            if line.hasPrefix("data:") {
                let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                currentData += payload
            }
        }

        if let decoded = decodeJSONRPCPayload(from: currentData) {
            if let err = decoded.error {
                throw MCPClientError.rpcError(err.code, err.message)
            }
            return decoded.result ?? .null
        }

        throw MCPClientError.invalidResponse
    }

    func decodeJSONRPCPayload(from payload: String) -> JSONRPCResponse? {
        guard
            !payload.isEmpty,
            let jsonData = payload.data(using: .utf8) else
        {
            return nil
        }
        return try? JSONDecoder().decode(JSONRPCResponse.self, from: jsonData)
    }

    private func currentHTTPSessionID() -> String? {
        guard case let .http(state) = transportState else { return nil }
        return state.sessionID
    }

    private func storeHTTPSessionID(_ sessionID: String) {
        guard case var .http(state) = transportState else { return }
        state.sessionID = sessionID
        transportState = .http(state)
    }
}
