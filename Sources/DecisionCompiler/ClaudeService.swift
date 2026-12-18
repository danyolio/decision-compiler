import Foundation

enum ClaudeError: LocalizedError, Equatable, Sendable {
    case missingAPIKey
    case invalidURL
    case httpError(statusCode: Int, message: String)
    case emptyResponse
    case networkError(String)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "Missing Anthropic API key — open ••• → API Keys… to add it."
        case .invalidURL:
            return "Invalid Anthropic API endpoint URL."
        case let .httpError(statusCode, message):
            let short = message.trimmingCharacters(in: .whitespacesAndNewlines)
            return short.isEmpty ? "Claude returned HTTP \(statusCode)." : "Claude HTTP \(statusCode): \(short.prefix(120))"
        case .emptyResponse:
            return "Claude returned an empty response."
        case let .networkError(reason):
            return "Claude network error: \(reason)"
        }
    }
}

struct ClaudeService: Sendable {
    let model: String

    init(model: String = ModelPreset.claudeHaiku55.modelId) {
        self.model = model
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
        guard let url = URL(string: "https://api.anthropic.com/") else { return }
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
            systemPrompt: ContextPromptBuilder.systemPrompt(base: GeminiService.systemPrompt, hasContext: hasContext),
            userContent: ContextPromptBuilder.userPrompt(transcript: transcript, context: context),
            temperature: 0.5,
            maxTokens: hasContext ? 1600 : 1200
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
            systemPrompt: ContextPromptBuilder.systemPrompt(base: GeminiService.deeperSystemPrompt, hasContext: hasContext),
            userContent: userMessage,
            temperature: 0.55,
            maxTokens: hasContext ? 1600 : 1200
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
        systemPrompt: String,
        userContent: String,
        temperature: Double,
        maxTokens: Int = 1200
    ) -> ClaudeMessagesRequest {
        ClaudeMessagesRequest(
            model: model,
            max_tokens: maxTokens,
            temperature: temperature,
            stream: true,
            system: systemPrompt,
            messages: [ClaudeMessage(role: "user", content: userContent)],
            output_config: ClaudeOutputConfig(
                format: ClaudeOutputFormat(
                    type: "json_schema",
                    schema: OpenAIService.strictBriefSchema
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
              let event = try? JSONDecoder().decode(ClaudeSSEEvent.self, from: data) else {
            return nil
        }

        if event.type == "content_block_delta",
           event.delta?.type == "text_delta",
           let text = event.delta?.text,
           !text.isEmpty {
            return text
        }
        return nil
    }

    private func executeStreamingRequest(
        body: ClaudeMessagesRequest,
        apiKey: String?,
        fallbackTranscript: String,
        onPartial: @Sendable @escaping (CompilationResult) async -> Void
    ) async throws -> CompilationResult {
        guard let apiKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines),
              !apiKey.isEmpty else {
            throw ClaudeError.missingAPIKey
        }

        guard let url = URL(string: "https://api.anthropic.com/v1/messages") else {
            throw ClaudeError.invalidURL
        }

        let encodedBody = try JSONEncoder().encode(body)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.httpBody = encodedBody

        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await Self.sharedSession.bytes(for: request)
        } catch {
            throw ClaudeError.networkError(error.localizedDescription)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw ClaudeError.networkError("Unexpected non-HTTP response.")
        }

        guard (200...299).contains(httpResponse.statusCode) else {
            var errorData = Data()
            do {
                for try await byte in bytes {
                    errorData.append(byte)
                    if errorData.count >= 8192 { break }
                }
            } catch {}
            let apiMessage = (try? JSONDecoder().decode(ClaudeErrorEnvelope.self, from: errorData))?.error?.message
                ?? String(data: errorData, encoding: .utf8)
                ?? ""
            throw ClaudeError.httpError(statusCode: httpResponse.statusCode, message: apiMessage)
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
            throw ClaudeError.networkError(error.localizedDescription)
        }

        let trimmed = accumulatedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ClaudeError.emptyResponse
        }

        return try GeminiService.decodePayloadJSON(trimmed, fallbackTranscript: fallbackTranscript)
    }
}

// MARK: - Claude Wire Models

struct ClaudeMessagesRequest: Encodable, Sendable {
    let model: String
    let max_tokens: Int
    let temperature: Double
    let stream: Bool
    let system: String
    let messages: [ClaudeMessage]
    let output_config: ClaudeOutputConfig
}

struct ClaudeMessage: Encodable, Sendable {
    let role: String
    let content: String
}

struct ClaudeOutputConfig: Encodable, Sendable {
    let format: ClaudeOutputFormat
}

struct ClaudeOutputFormat: Encodable, Sendable {
    let type: String
    let schema: StrictJSONSchema
}

private struct ClaudeSSEEvent: Decodable {
    let type: String?
    let delta: Delta?

    struct Delta: Decodable {
        let type: String?
        let text: String?
    }
}

private struct ClaudeErrorEnvelope: Decodable {
    let error: APIError?

    struct APIError: Decodable {
        let message: String?
    }
}
