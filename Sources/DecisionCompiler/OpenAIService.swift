import Foundation

enum OpenAIError: LocalizedError, Equatable, Sendable {
    case missingAPIKey
    case invalidURL
    case httpError(statusCode: Int, message: String)
    case emptyResponse
    case networkError(String)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "Missing OpenAI API key — open ••• → API Keys… to add it."
        case .invalidURL:
            return "Invalid OpenAI API endpoint URL."
        case let .httpError(statusCode, message):
            let short = message.trimmingCharacters(in: .whitespacesAndNewlines)
            return short.isEmpty ? "OpenAI returned HTTP \(statusCode)." : "OpenAI HTTP \(statusCode): \(short.prefix(120))"
        case .emptyResponse:
            return "OpenAI returned an empty response."
        case let .networkError(reason):
            return "OpenAI network error: \(reason)"
        }
    }
}

struct OpenAIService: Sendable {
    let model: String
    let reasoningEffort: String?

    init(
        model: String = ModelPreset.openaiGPT54Mini.modelId,
        reasoningEffort: String? = ModelPreset.openaiGPT54Mini.reasoningEffort
    ) {
        self.model = model
        self.reasoningEffort = reasoningEffort
    }

    private static let sharedSession: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 75
        configuration.waitsForConnectivity = false
        configuration.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: configuration)
    }()

    static func prewarmConnection() {
        guard let url = URL(string: "https://api.openai.com/") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 4
        sharedSession.dataTask(with: request) { _, _, _ in }.resume()
    }

    func compileStreaming(
        transcript: String,
        context: CompiledContext? = nil,
        apiKey: String?,
        onPartial: @Sendable @escaping (CompilationResult) async -> Void
    ) async throws -> CompilationResult {
        let hasContext = (context?.isEmpty == false)
        let body = Self.buildRequestBody(
            model: model,
            instructions: ContextPromptBuilder.systemPrompt(base: GeminiService.systemPrompt, hasContext: hasContext),
            input: ContextPromptBuilder.userPrompt(transcript: transcript, context: context),
            reasoningEffort: reasoningEffort
        )
        return try await executeStreamingRequest(
            body: body,
            apiKey: apiKey,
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
        apiKey: String?,
        onPartial: @Sendable @escaping (CompilationResult) async -> Void
    ) async throws -> CompilationResult {
        let hasContext = (context?.isEmpty == false)
        let userMessage = ContextPromptBuilder.deeperUserPrompt(
            rawTranscript: rawTranscript,
            currentPrompt: currentPrompt,
            alreadyDecidedCategories: alreadyDecidedCategories,
            depth: depth,
            context: context
        )
        let body = Self.buildRequestBody(
            model: model,
            instructions: ContextPromptBuilder.systemPrompt(base: GeminiService.deeperSystemPrompt, hasContext: hasContext),
            input: userMessage,
            reasoningEffort: reasoningEffort
        )
        return try await executeStreamingRequest(
            body: body,
            apiKey: apiKey,
            fallbackTranscript: rawTranscript,
            onPartial: onPartial
        )
    }

    static func buildRequestBody(
        model: String,
        instructions: String,
        input: String,
        reasoningEffort: String? = nil
    ) -> OpenAIResponsesRequest {
        OpenAIResponsesRequest(
            model: model,
            instructions: instructions,
            input: input,
            stream: true,
            reasoning: reasoningEffort.map { OpenAIReasoningConfig(effort: $0) },
            text: OpenAITextConfig(
                format: OpenAITextFormat(
                    type: "json_schema",
                    name: "decision_brief",
                    strict: true,
                    schema: strictBriefSchema
                )
            )
        )
    }

    static func extractDeltaText(fromSSELine line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("data:") else { return nil }
        let payload = trimmed.dropFirst(5).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !payload.isEmpty, payload != "[DONE]",
              let data = payload.data(using: .utf8),
              let event = try? JSONDecoder().decode(OpenAISSEEvent.self, from: data) else {
            return nil
        }

        if event.type == "response.output_text.delta", let delta = event.delta, !delta.isEmpty {
            return delta
        }
        return nil
    }

    private func executeStreamingRequest(
        body: OpenAIResponsesRequest,
        apiKey: String?,
        fallbackTranscript: String,
        onPartial: @Sendable @escaping (CompilationResult) async -> Void
    ) async throws -> CompilationResult {
        guard let apiKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines),
              !apiKey.isEmpty else {
            throw OpenAIError.missingAPIKey
        }

        guard let url = URL(string: "https://api.openai.com/v1/responses") else {
            throw OpenAIError.invalidURL
        }

        let encodedBody = try JSONEncoder().encode(body)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = encodedBody

        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await Self.sharedSession.bytes(for: request)
        } catch {
            throw OpenAIError.networkError(error.localizedDescription)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw OpenAIError.networkError("Unexpected non-HTTP response.")
        }

        guard (200...299).contains(httpResponse.statusCode) else {
            var errorData = Data()
            do {
                for try await byte in bytes {
                    errorData.append(byte)
                    if errorData.count >= 8192 { break }
                }
            } catch {}
            let apiMessage = (try? JSONDecoder().decode(OpenAIErrorEnvelope.self, from: errorData))?.error?.message
                ?? String(data: errorData, encoding: .utf8)
                ?? ""
            throw OpenAIError.httpError(statusCode: httpResponse.statusCode, message: apiMessage)
        }

        var accumulatedText = ""
        var lastEmittedCounts = (missing: 0, decisions: 0)

        do {
            for try await line in bytes.lines {
                try Task.checkCancellation()
                guard let delta = Self.extractDeltaText(fromSSELine: line) else { continue }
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
            throw OpenAIError.networkError(error.localizedDescription)
        }

        let trimmed = accumulatedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw OpenAIError.emptyResponse
        }

        return try GeminiService.decodePayloadJSON(trimmed, fallbackTranscript: fallbackTranscript)
    }

    static let strictBriefSchema = StrictJSONSchema(
        type: "object",
        properties: [
            "goal": StrictJSONSchema(type: "string"),
            "missing": StrictJSONSchema(
                type: "array",
                items: StrictJSONSchema(
                    type: "object",
                    properties: [
                        "label": StrictJSONSchema(type: "string"),
                        "q": StrictJSONSchema(type: "string"),
                        "example": StrictJSONSchema(type: "string"),
                        "prefix": StrictJSONSchema(type: "string")
                    ],
                    required: ["label", "q", "example", "prefix"],
                    additionalProperties: false
                )
            ),
            "decisions": StrictJSONSchema(
                type: "array",
                items: StrictJSONSchema(
                    type: "object",
                    properties: [
                        "cat": StrictJSONSchema(type: "string"),
                        "q": StrictJSONSchema(type: "string"),
                        "opts": StrictJSONSchema(
                            type: "array",
                            items: StrictJSONSchema(
                                type: "object",
                                properties: [
                                    "label": StrictJSONSchema(type: "string"),
                                    "frag": StrictJSONSchema(type: "string")
                                ],
                                required: ["label", "frag"],
                                additionalProperties: false
                            )
                        )
                    ],
                    required: ["cat", "q", "opts"],
                    additionalProperties: false
                )
            )
        ],
        required: ["goal", "missing", "decisions"],
        additionalProperties: false
    )
}

// MARK: - OpenAI Wire Models & Shared Strict JSON Schema

final class StrictJSONSchema: Encodable, @unchecked Sendable {
    let type: String
    let properties: [String: StrictJSONSchema]?
    let items: StrictJSONSchema?
    let required: [String]?
    let additionalProperties: Bool?

    init(
        type: String,
        properties: [String: StrictJSONSchema]? = nil,
        items: StrictJSONSchema? = nil,
        required: [String]? = nil,
        additionalProperties: Bool? = nil
    ) {
        self.type = type
        self.properties = properties
        self.items = items
        self.required = required
        self.additionalProperties = additionalProperties
    }
}

struct OpenAIResponsesRequest: Encodable, Sendable {
    let model: String
    let instructions: String
    let input: String
    let stream: Bool
    let reasoning: OpenAIReasoningConfig?
    let text: OpenAITextConfig
}

struct OpenAIReasoningConfig: Encodable, Sendable {
    let effort: String
}

struct OpenAITextConfig: Encodable, Sendable {
    let format: OpenAITextFormat
}

struct OpenAITextFormat: Encodable, Sendable {
    let type: String
    let name: String
    let strict: Bool
    let schema: StrictJSONSchema
}

private struct OpenAISSEEvent: Decodable {
    let type: String?
    let delta: String?
}

private struct OpenAIErrorEnvelope: Decodable {
    let error: APIError?

    struct APIError: Decodable {
        let message: String?
    }
}
