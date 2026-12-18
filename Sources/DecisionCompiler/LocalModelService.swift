import Foundation

enum LocalRuntimeKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case ollama
    case openAICompatible

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .ollama: return "Ollama"
        case .openAICompatible: return "LM Studio / OpenAI-Compat"
        }
    }

    var shortName: String {
        switch self {
        case .ollama: return "Ollama"
        case .openAICompatible: return "LM Studio"
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .ollama: return "http://127.0.0.1:11434"
        case .openAICompatible: return "http://127.0.0.1:1234"
        }
    }
}

struct LocalModelOption: Identifiable, Equatable, Hashable, Codable, Sendable {
    let runtime: LocalRuntimeKind
    let modelName: String
    let baseURL: String

    var id: String {
        "\(runtime.rawValue):\(baseURL):\(modelName)"
    }

    var shortLabel: String {
        Self.shortDisplayName(for: modelName)
    }

    var menuLabel: String {
        "\(modelName) (\(runtime.shortName))"
    }

    static func shortDisplayName(for modelName: String) -> String {
        let trimmed = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Local" }
        let leaf = trimmed.split(separator: "/").last.map(String.init) ?? trimmed
        if leaf.count <= 18 {
            return leaf
        }
        return String(leaf.prefix(16)) + "…"
    }
}

struct LocalModelConfig: Equatable, Codable, Sendable {
    var runtime: LocalRuntimeKind
    var baseURL: String
    var modelName: String

    init(
        runtime: LocalRuntimeKind = .ollama,
        baseURL: String? = nil,
        modelName: String = "gemma3:12b"
    ) {
        self.runtime = runtime
        let trimmedURL = (baseURL ?? runtime.defaultBaseURL).trimmingCharacters(in: .whitespacesAndNewlines)
        self.baseURL = trimmedURL.isEmpty ? runtime.defaultBaseURL : trimmedURL
        self.modelName = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum LocalModelError: LocalizedError, Equatable, Sendable {
    case invalidBaseURL(String)
    case missingModelName
    case serverUnreachable(LocalRuntimeKind, String)
    case httpError(statusCode: Int, message: String)
    case emptyResponse
    case networkError(String)

    var errorDescription: String? {
        switch self {
        case let .invalidBaseURL(url):
            return "Invalid local server URL '\(url)'."
        case .missingModelName:
            return "Enter or detect a local model name (e.g. gemma3:12b) in API Keys & Models."
        case let .serverUnreachable(runtime, url):
            return "\(runtime.shortName) isn't reachable at \(url). Start \(runtime.shortName) first."
        case let .httpError(statusCode, message):
            let clean = message.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? "Local server returned HTTP \(statusCode)." : "Local HTTP \(statusCode): \(clean.prefix(120))"
        case .emptyResponse:
            return "Local model returned an empty response."
        case let .networkError(reason):
            return "Local model error: \(reason)"
        }
    }
}

struct LocalModelService: Sendable {
    let config: LocalModelConfig

    init(config: LocalModelConfig = LocalModelConfig()) {
        self.config = config
    }

    private static let sharedSession: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 90
        configuration.timeoutIntervalForResource = 120
        configuration.waitsForConnectivity = false
        configuration.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: configuration)
    }()

    private static let discoverySession: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 1.8
        configuration.timeoutIntervalForResource = 2.5
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    // MARK: - Discovery

    static func discoverModels(
        ollamaURL: String = LocalRuntimeKind.ollama.defaultBaseURL,
        openAICompatibleURL: String = LocalRuntimeKind.openAICompatible.defaultBaseURL
    ) async -> [LocalModelOption] {
        async let ollamaModels = discoverOllamaModels(baseURL: ollamaURL)
        async let openAIModels = discoverOpenAICompatibleModels(baseURL: openAICompatibleURL)
        let combined = await ollamaModels + openAIModels
        return sortAndFilterDiscoveredModels(combined)
    }

    static func sortAndFilterDiscoveredModels(_ models: [LocalModelOption]) -> [LocalModelOption] {
        var seenIDs = Set<String>()
        let filtered = models.filter { option in
            let lower = option.modelName.lowercased()
            guard !lower.isEmpty,
                  !lower.contains("embed"),
                  !lower.contains("bge-"),
                  !lower.contains("minilm"),
                  !lower.contains("rerank") else {
                return false
            }
            return seenIDs.insert(option.id).inserted
        }

        return filtered.sorted { lhs, rhs in
            let lhsGemma = lhs.modelName.lowercased().contains("gemma")
            let rhsGemma = rhs.modelName.lowercased().contains("gemma")
            if lhsGemma != rhsGemma {
                return lhsGemma
            }
            if lhs.runtime != rhs.runtime {
                return lhs.runtime == .ollama
            }
            return lhs.modelName.localizedStandardCompare(rhs.modelName) == .orderedAscending
        }
    }

    private static func discoverOllamaModels(baseURL: String) async -> [LocalModelOption] {
        let normalized = normalizedBaseURLString(baseURL, fallback: LocalRuntimeKind.ollama.defaultBaseURL)
        guard let url = endpointURL(base: normalized, path: "/api/tags") else { return [] }

        var request = URLRequest(url: url)
        request.timeoutInterval = 1.8

        guard let (data, response) = try? await discoverySession.data(for: request),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(OllamaTagsResponse.self, from: data) else {
            return []
        }

        return decoded.models.compactMap { entry in
            let name = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            return LocalModelOption(runtime: .ollama, modelName: name, baseURL: normalized)
        }
    }

    private static func discoverOpenAICompatibleModels(baseURL: String) async -> [LocalModelOption] {
        let normalized = normalizedBaseURLString(baseURL, fallback: LocalRuntimeKind.openAICompatible.defaultBaseURL)
        guard let url = openAIEndpointURL(base: normalized, pathSuffix: "models") else { return [] }

        var request = URLRequest(url: url)
        request.timeoutInterval = 1.8

        guard let (data, response) = try? await discoverySession.data(for: request),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(OpenAIModelsListResponse.self, from: data) else {
            return []
        }

        return decoded.data.compactMap { entry in
            let name = entry.id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            return LocalModelOption(runtime: .openAICompatible, modelName: name, baseURL: normalized)
        }
    }

    // MARK: - Streaming Compilation

    func compileStreaming(
        transcript: String,
        context: CompiledContext? = nil,
        onPartial: @Sendable @escaping (CompilationResult) async -> Void
    ) async throws -> CompilationResult {
        let hasContext = (context?.isEmpty == false)
        let systemPrompt = ContextPromptBuilder.systemPrompt(base: GeminiService.systemPrompt, hasContext: hasContext)
        let userContent = ContextPromptBuilder.userPrompt(transcript: transcript, context: context)
        return try await executeChatStreaming(
            systemPrompt: systemPrompt,
            userContent: userContent,
            temperature: 0.45,
            fallbackTranscript: transcript,
            onPartial: onPartial
        )
    }

    func compileDeeperStreaming(
        rawTranscript: String,
        currentPrompt: String,
        alreadyDecidedCategories: [String],
        depth: Int,
        context: CompiledContext? = nil,
        onPartial: @Sendable @escaping (CompilationResult) async -> Void
    ) async throws -> CompilationResult {
        let hasContext = (context?.isEmpty == false)
        let systemPrompt = ContextPromptBuilder.systemPrompt(base: GeminiService.deeperSystemPrompt, hasContext: hasContext)
        let userContent = ContextPromptBuilder.deeperUserPrompt(
            rawTranscript: rawTranscript,
            currentPrompt: currentPrompt,
            alreadyDecidedCategories: alreadyDecidedCategories,
            depth: depth,
            context: context
        )
        return try await executeChatStreaming(
            systemPrompt: systemPrompt,
            userContent: userContent,
            temperature: 0.5,
            fallbackTranscript: rawTranscript,
            onPartial: onPartial
        )
    }

    // MARK: - Request Builders & Stream Extractors

    static func buildOllamaChatBody(
        model: String,
        systemPrompt: String,
        userContent: String,
        temperature: Double
    ) -> OllamaChatRequest {
        OllamaChatRequest(
            model: model,
            messages: [
                LocalChatMessage(role: "system", content: systemPrompt),
                LocalChatMessage(role: "user", content: userContent)
            ],
            stream: true,
            keep_alive: "10m",
            format: OpenAIService.strictBriefSchema,
            options: OllamaOptions(temperature: temperature)
        )
    }

    static func buildOpenAICompatibleChatBody(
        model: String,
        systemPrompt: String,
        userContent: String,
        temperature: Double,
        includeResponseFormat: Bool = true
    ) -> LocalOpenAIChatRequest {
        let format = includeResponseFormat
            ? LocalOpenAIResponseFormat(
                type: "json_schema",
                json_schema: LocalOpenAIJSONSchemaWrapper(
                    name: "decision_brief",
                    strict: true,
                    schema: OpenAIService.strictBriefSchema
                )
            )
            : nil

        return LocalOpenAIChatRequest(
            model: model,
            messages: [
                LocalChatMessage(role: "system", content: systemPrompt),
                LocalChatMessage(role: "user", content: userContent)
            ],
            stream: true,
            temperature: temperature,
            response_format: format
        )
    }

    static func extractOllamaDelta(fromLine line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = trimmed.data(using: .utf8),
              let chunk = try? JSONDecoder().decode(OllamaStreamChunk.self, from: data),
              let content = chunk.message?.content,
              !content.isEmpty else {
            return nil
        }
        return content
    }

    static func extractOpenAICompatibleDelta(fromSSELine line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("data:") else { return nil }
        let payload = trimmed.dropFirst(5).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !payload.isEmpty,
              payload != "[DONE]",
              let data = payload.data(using: .utf8),
              let chunk = try? JSONDecoder().decode(LocalOpenAISSEChunk.self, from: data),
              let content = chunk.choices?.first?.delta?.content,
              !content.isEmpty else {
            return nil
        }
        return content
    }

    // MARK: - Transport

    private func executeChatStreaming(
        systemPrompt: String,
        userContent: String,
        temperature: Double,
        fallbackTranscript: String,
        onPartial: @Sendable @escaping (CompilationResult) async -> Void
    ) async throws -> CompilationResult {
        let model = config.modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else {
            throw LocalModelError.missingModelName
        }

        switch config.runtime {
        case .ollama:
            return try await streamOllama(
                model: model,
                systemPrompt: systemPrompt,
                userContent: userContent,
                temperature: temperature,
                fallbackTranscript: fallbackTranscript,
                onPartial: onPartial
            )

        case .openAICompatible:
            do {
                return try await streamOpenAICompatible(
                    model: model,
                    systemPrompt: systemPrompt,
                    userContent: userContent,
                    temperature: temperature,
                    includeResponseFormat: true,
                    fallbackTranscript: fallbackTranscript,
                    onPartial: onPartial
                )
            } catch let LocalModelError.httpError(statusCode, _) where statusCode == 400 || statusCode == 422 {
                // Retry once without strict json_schema for servers that don't support OpenAI json_schema response_format.
                let fallbackSystem = systemPrompt + """


                Return ONLY strictly valid JSON matching this exact shape (no markdown fences):
                {"goal":"<string>","missing":[{"label":"<string>","q":"<string>","example":"<string>","prefix":"<string>"}],"decisions":[{"cat":"<string>","q":"<string>","opts":[{"label":"<string>","frag":"<string>"}]}]}
                """
                return try await streamOpenAICompatible(
                    model: model,
                    systemPrompt: fallbackSystem,
                    userContent: userContent,
                    temperature: temperature,
                    includeResponseFormat: false,
                    fallbackTranscript: fallbackTranscript,
                    onPartial: onPartial
                )
            }
        }
    }

    private func streamOllama(
        model: String,
        systemPrompt: String,
        userContent: String,
        temperature: Double,
        fallbackTranscript: String,
        onPartial: @Sendable @escaping (CompilationResult) async -> Void
    ) async throws -> CompilationResult {
        let normalized = Self.normalizedBaseURLString(config.baseURL, fallback: LocalRuntimeKind.ollama.defaultBaseURL)
        guard let url = Self.endpointURL(base: normalized, path: "/api/chat") else {
            throw LocalModelError.invalidBaseURL(config.baseURL)
        }

        let body = Self.buildOllamaChatBody(
            model: model,
            systemPrompt: systemPrompt,
            userContent: userContent,
            temperature: temperature
        )

        return try await performStreamRequest(
            url: url,
            bodyData: try JSONEncoder().encode(body),
            baseURLForErrors: normalized,
            fallbackTranscript: fallbackTranscript,
            extractDelta: Self.extractOllamaDelta(fromLine:),
            onPartial: onPartial
        )
    }

    private func streamOpenAICompatible(
        model: String,
        systemPrompt: String,
        userContent: String,
        temperature: Double,
        includeResponseFormat: Bool,
        fallbackTranscript: String,
        onPartial: @Sendable @escaping (CompilationResult) async -> Void
    ) async throws -> CompilationResult {
        let normalized = Self.normalizedBaseURLString(config.baseURL, fallback: LocalRuntimeKind.openAICompatible.defaultBaseURL)
        guard let url = Self.openAIEndpointURL(base: normalized, pathSuffix: "chat/completions") else {
            throw LocalModelError.invalidBaseURL(config.baseURL)
        }

        let body = Self.buildOpenAICompatibleChatBody(
            model: model,
            systemPrompt: systemPrompt,
            userContent: userContent,
            temperature: temperature,
            includeResponseFormat: includeResponseFormat
        )

        return try await performStreamRequest(
            url: url,
            bodyData: try JSONEncoder().encode(body),
            baseURLForErrors: normalized,
            fallbackTranscript: fallbackTranscript,
            extractDelta: Self.extractOpenAICompatibleDelta(fromSSELine:),
            onPartial: onPartial
        )
    }

    private func performStreamRequest(
        url: URL,
        bodyData: Data,
        baseURLForErrors: String,
        fallbackTranscript: String,
        extractDelta: @Sendable (String) -> String?,
        onPartial: @Sendable @escaping (CompilationResult) async -> Void
    ) async throws -> CompilationResult {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = bodyData

        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await Self.sharedSession.bytes(for: request)
        } catch let urlError as URLError where urlError.code == .cannotConnectToHost || urlError.code == .timedOut || urlError.code == .cannotFindHost {
            throw LocalModelError.serverUnreachable(config.runtime, baseURLForErrors)
        } catch {
            throw LocalModelError.networkError(error.localizedDescription)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw LocalModelError.networkError("Unexpected non-HTTP response.")
        }

        guard (200...299).contains(httpResponse.statusCode) else {
            var errorData = Data()
            do {
                for try await byte in bytes {
                    errorData.append(byte)
                    if errorData.count >= 8192 { break }
                }
            } catch {}
            let message = (try? JSONDecoder().decode(LocalErrorEnvelope.self, from: errorData))?.resolvedMessage
                ?? String(data: errorData, encoding: .utf8)
                ?? ""
            throw LocalModelError.httpError(statusCode: httpResponse.statusCode, message: message)
        }

        var accumulatedText = ""
        var lastEmittedCounts = (missing: 0, decisions: 0)

        do {
            for try await line in bytes.lines {
                try Task.checkCancellation()
                guard let delta = extractDelta(line) else { continue }
                accumulatedText += delta
                if let partial = StreamingBriefParser.parsePartial(accumulatedText, fallbackTranscript: fallbackTranscript) {
                    let counts = (missing: partial.resolvedMissingInputs.count, decisions: partial.decisions.count)
                    if counts.missing > lastEmittedCounts.missing || counts.decisions > lastEmittedCounts.decisions {
                        lastEmittedCounts = counts
                        await onPartial(partial)
                    }
                }
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw LocalModelError.networkError(error.localizedDescription)
        }

        let trimmed = accumulatedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw LocalModelError.emptyResponse
        }

        if let jsonSlice = extractJSONObjectSlice(from: trimmed) {
            return try GeminiService.decodePayloadJSON(jsonSlice, fallbackTranscript: fallbackTranscript)
        }
        return try GeminiService.decodePayloadJSON(trimmed, fallbackTranscript: fallbackTranscript)
    }

    private func extractJSONObjectSlice(from text: String) -> String? {
        guard let first = text.firstIndex(of: "{"),
              let last = text.lastIndex(of: "}"),
              first <= last else {
            return nil
        }
        return String(text[first...last])
    }

    // MARK: - URL Helpers

    private static func normalizedBaseURLString(_ raw: String, fallback: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { trimmed = fallback }
        if !trimmed.contains("://") {
            trimmed = "http://" + trimmed
        }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }

    private static func endpointURL(base: String, path: String) -> URL? {
        let normalizedPath = path.hasPrefix("/") ? path : "/" + path
        return URL(string: base + normalizedPath)
    }

    private static func openAIEndpointURL(base: String, pathSuffix: String) -> URL? {
        let suffix = pathSuffix.hasPrefix("/") ? String(pathSuffix.dropFirst()) : pathSuffix
        if base.hasSuffix("/v1") {
            return URL(string: "\(base)/\(suffix)")
        }
        return URL(string: "\(base)/v1/\(suffix)")
    }
}

// MARK: - Wire Models

struct OllamaChatRequest: Encodable, Sendable {
    let model: String
    let messages: [LocalChatMessage]
    let stream: Bool
    let keep_alive: String
    let format: StrictJSONSchema
    let options: OllamaOptions
}

struct OllamaOptions: Encodable, Sendable {
    let temperature: Double
}

struct LocalOpenAIChatRequest: Encodable, Sendable {
    let model: String
    let messages: [LocalChatMessage]
    let stream: Bool
    let temperature: Double
    let response_format: LocalOpenAIResponseFormat?
}

struct LocalOpenAIResponseFormat: Encodable, Sendable {
    let type: String
    let json_schema: LocalOpenAIJSONSchemaWrapper
}

struct LocalOpenAIJSONSchemaWrapper: Encodable, Sendable {
    let name: String
    let strict: Bool
    let schema: StrictJSONSchema
}

struct LocalChatMessage: Encodable, Sendable {
    let role: String
    let content: String
}

private struct OllamaTagsResponse: Decodable {
    struct Model: Decodable {
        let name: String
    }
    let models: [Model]
}

private struct OllamaStreamChunk: Decodable {
    struct Message: Decodable {
        let content: String?
    }
    let message: Message?
}

private struct OpenAIModelsListResponse: Decodable {
    struct Model: Decodable {
        let id: String
    }
    let data: [Model]
}

private struct LocalOpenAISSEChunk: Decodable {
    struct Choice: Decodable {
        struct Delta: Decodable {
            let content: String?
        }
        let delta: Delta?
    }
    let choices: [Choice]?
}

private struct LocalErrorEnvelope: Decodable {
    let error: StringOrErrorObject?

    enum StringOrErrorObject: Decodable {
        case text(String)
        case object(String?)

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let str = try? container.decode(String.self) {
                self = .text(str)
                return
            }
            if let obj = try? container.decode(MessageObj.self) {
                self = .object(obj.message)
                return
            }
            self = .object(nil)
        }

        struct MessageObj: Decodable {
            let message: String?
        }
    }

    var resolvedMessage: String? {
        switch error {
        case let .text(str): return str
        case let .object(msg): return msg
        case nil: return nil
        }
    }
}
