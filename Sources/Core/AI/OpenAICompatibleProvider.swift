import Foundation

public struct OpenAICompatibleProvider: AIProviderProtocol {
    public let id: String
    public let displayName: String
    public let baseURL: String
    public let apiKey: String
    public let timeoutInterval: TimeInterval

    private let session: URLSession

    public init(
        id: String = "openai-compatible",
        displayName: String = "OpenAI Compatible",
        baseURL: String,
        apiKey: String,
        timeoutInterval: TimeInterval = 60,
        session: URLSession = .shared
    ) {
        self.id = id
        self.displayName = displayName
        self.baseURL = Self.normalizeBaseURL(baseURL)
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.timeoutInterval = timeoutInterval
        self.session = session
    }

    public static func normalizeBaseURL(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }

    public func stream(request chatRequest: ChatRequest) -> AsyncThrowingStream<StreamEvent, Error> {
        let baseURL = self.baseURL
        let apiKey = self.apiKey
        let timeoutInterval = self.timeoutInterval
        let session = self.session

        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let endpoint = "\(baseURL)/chat/completions"
                    guard let url = URL(string: endpoint),
                          let scheme = url.scheme?.lowercased(),
                          scheme == "http" || scheme == "https" else {
                        continuation.finish(throwing: AIError.invalidURL(endpoint))
                        return
                    }

                    var urlRequest = URLRequest(url: url, timeoutInterval: timeoutInterval)
                    urlRequest.httpMethod = "POST"
                    urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    urlRequest.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    if !apiKey.isEmpty {
                        urlRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
                    }

                    urlRequest.httpBody = try Self.encodeRequestBody(chatRequest)

                    let (bytes, response) = try await session.bytes(for: urlRequest)
                    guard let http = response as? HTTPURLResponse else {
                        continuation.finish(throwing: AIError.invalidResponse)
                        return
                    }

                    guard http.statusCode == 200 else {
                        var errorData = Data()
                        for try await byte in bytes {
                            errorData.append(byte)
                            if errorData.count >= 1024 { break }
                        }
                        let snippet = Self.extractErrorSnippet(from: errorData)
                        continuation.finish(throwing: AIError.httpStatus(http.statusCode, snippet))
                        return
                    }

                    var filter = ReasoningStreamFilter()
                    var receivedAnyContent = false

                    for try await line in bytes.lines {
                        guard !Task.isCancelled else { break }
                        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard trimmed.hasPrefix("data:") else { continue }
                        let payload = trimmed.dropFirst(5).trimmingCharacters(in: .whitespacesAndNewlines)
                        if payload == "[DONE]" { break }
                        guard let data = payload.data(using: .utf8) else { continue }

                        let parsed = Self.parseSSEChunk(data)
                        if let reasoning = parsed.reasoning, !reasoning.isEmpty {
                            receivedAnyContent = true
                            continuation.yield(.reasoningDelta(reasoning))
                        }
                        if let content = parsed.content, !content.isEmpty {
                            let split = filter.pushContent(content)
                            if !split.reasoning.isEmpty {
                                receivedAnyContent = true
                                continuation.yield(.reasoningDelta(split.reasoning))
                            }
                            if !split.content.isEmpty {
                                receivedAnyContent = true
                                continuation.yield(.contentDelta(split.content))
                            }
                        }
                        if let usage = parsed.usage {
                            continuation.yield(.usage(usage))
                        }
                    }

                    if Task.isCancelled {
                        continuation.finish(throwing: AIError.cancelled)
                        return
                    }

                    let tail = filter.finish()
                    if !tail.reasoning.isEmpty {
                        receivedAnyContent = true
                        continuation.yield(.reasoningDelta(tail.reasoning))
                    }
                    if !tail.content.isEmpty {
                        receivedAnyContent = true
                        continuation.yield(.contentDelta(tail.content))
                    }

                    guard receivedAnyContent else {
                        continuation.finish(throwing: AIError.emptyResponse)
                        return
                    }
                    continuation.yield(.finished)
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: AIError.cancelled)
                } catch let urlError as URLError where urlError.code == .cancelled {
                    continuation.finish(throwing: AIError.cancelled)
                } catch {
                    continuation.finish(throwing: error)
                }
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    public func listModels() async throws -> [ModelDescriptor] {
        let endpoint = "\(baseURL)/models"
        guard let url = URL(string: endpoint),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw AIError.invalidURL(endpoint)
        }
        var request = URLRequest(url: url, timeoutInterval: 10)
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AIError.invalidResponse
        }
        guard http.statusCode == 200 else {
            throw AIError.httpStatus(http.statusCode, Self.extractErrorSnippet(from: data))
        }
        let decoded = try JSONDecoder().decode(ModelListDTO.self, from: data)
        var seen = Set<String>()
        return (decoded.data ?? [])
            .filter { seen.insert($0.id).inserted }
            .sorted { $0.id.localizedCaseInsensitiveCompare($1.id) == .orderedAscending }
            .map { ModelDescriptor(id: $0.id, created: $0.created) }
    }

    // MARK: - Payload Encoding & Parsing

    public static func encodeRequestBody(_ request: ChatRequest) throws -> Data {
        var jsonMessages: [[String: Any]] = [
            ["role": "system", "content": request.systemPrompt]
        ]

        for message in request.messages where message.role != .system {
            let hasImage = message.parts.contains { part in
                if case .image = part { return true }
                return false
            }
            if hasImage {
                var contentBlocks: [[String: Any]] = []
                for part in message.parts {
                    switch part {
                    case .text(let text):
                        contentBlocks.append(["type": "text", "text": text])
                    case .quotedSnippet(let text, let surrounding):
                        let wrapped = surrounding.map { "<quote>\(text)</quote>\n<surrounding>\($0)</surrounding>" } ?? "<quote>\(text)</quote>"
                        contentBlocks.append(["type": "text", "text": wrapped])
                    case .image(let data, let mimeType):
                        let base64 = data.base64EncodedString()
                        contentBlocks.append([
                            "type": "image_url",
                            "image_url": ["url": "data:\(mimeType);base64,\(base64)"]
                        ])
                    }
                }
                jsonMessages.append([
                    "role": message.role.rawValue,
                    "content": contentBlocks
                ])
            } else {
                let text = message.parts.compactMap { part -> String? in
                    switch part {
                    case .text(let t): return t
                    case .quotedSnippet(let t, let surrounding):
                        return surrounding.map { "<quote>\(t)</quote>\n<surrounding>\($0)</surrounding>" } ?? "<quote>\(t)</quote>"
                    case .image: return nil
                    }
                }.joined(separator: "\n\n")
                jsonMessages.append([
                    "role": message.role.rawValue,
                    "content": text
                ])
            }
        }

        var payload: [String: Any] = [
            "model": request.model,
            "messages": jsonMessages,
            "stream": true
        ]
        if let temperature = request.temperature {
            payload["temperature"] = temperature
        }
        return try JSONSerialization.data(withJSONObject: payload)
    }

    public struct ParsedSSEChunk: Sendable, Equatable {
        public let reasoning: String?
        public let content: String?
        public let usage: TokenUsage?

        public init(reasoning: String? = nil, content: String? = nil, usage: TokenUsage? = nil) {
            self.reasoning = reasoning
            self.content = content
            self.usage = usage
        }
    }

    public static func parseSSEChunk(_ data: Data) -> ParsedSSEChunk {
        guard let decoded = try? JSONDecoder().decode(StreamChunkDTO.self, from: data) else {
            return ParsedSSEChunk()
        }
        let delta = decoded.choices?.first?.delta
        let reasoning = delta?.reasoningContent ?? delta?.reasoning
        let content = delta?.content
        let usage: TokenUsage?
        if let u = decoded.usage, let prompt = u.promptTokens, let completion = u.completionTokens {
            usage = TokenUsage(promptTokens: prompt, completionTokens: completion)
        } else {
            usage = nil
        }
        return ParsedSSEChunk(reasoning: reasoning, content: content, usage: usage)
    }

    private static func extractErrorSnippet(from data: Data) -> String? {
        guard !data.isEmpty else { return nil }
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let errorObj = json["error"] as? [String: Any],
           let message = errorObj["message"] as? String {
            let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return String(trimmed.prefix(240)) }
        }
        let raw = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? nil : String(raw.prefix(240))
    }

    // MARK: - DTOs

    private struct ModelListDTO: Decodable {
        struct Item: Decodable {
            let id: String
            let created: Int?
        }
        let data: [Item]?
    }

    private struct StreamChunkDTO: Decodable {
        struct Choice: Decodable {
            struct Delta: Decodable {
                let content: String?
                let reasoningContent: String?
                let reasoning: String?

                enum CodingKeys: String, CodingKey {
                    case content
                    case reasoningContent = "reasoning_content"
                    case reasoning
                }
            }
            let delta: Delta?
        }
        struct Usage: Decodable {
            let promptTokens: Int?
            let completionTokens: Int?

            enum CodingKeys: String, CodingKey {
                case promptTokens = "prompt_tokens"
                case completionTokens = "completion_tokens"
            }
        }
        let choices: [Choice]?
        let usage: Usage?
    }
}
