import Foundation

enum GeminiError: LocalizedError, Equatable, Sendable {
    case missingAPIKey
    case invalidURL
    case httpError(statusCode: Int, message: String)
    case emptyResponse
    case decodingFailed(String)
    case networkError(String)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "Missing GEMINI_API_KEY — add it in Config.swift or switch to Mock."
        case .invalidURL:
            return "Invalid Gemini API endpoint URL."
        case let .httpError(statusCode, message):
            let short = message.trimmingCharacters(in: .whitespacesAndNewlines)
            if short.isEmpty {
                return "Gemini returned HTTP \(statusCode)."
            }
            return "Gemini HTTP \(statusCode): \(short.prefix(120))"
        case .emptyResponse:
            return "Gemini returned an empty response."
        case let .decodingFailed(reason):
            return "Failed to parse Gemini JSON: \(reason)"
        case let .networkError(reason):
            return "Network error: \(reason)"
        }
    }
}

struct GeminiService: Sendable {
    let model: String
    let thinkingLevel: String?

    init(
        model: String = Config.geminiModel,
        thinkingLevel: String? = Config.geminiThinkingLevel
    ) {
        self.model = model
        self.thinkingLevel = thinkingLevel
    }

    private static let sharedSession: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 75
        configuration.waitsForConnectivity = false
        configuration.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: configuration)
    }()

    /// Warms DNS + TCP + TLS + HTTP/2 ahead of compile so the first user request doesn't pay handshake latency.
    static func prewarmConnection() {
        guard let url = URL(string: "https://generativelanguage.googleapis.com/") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 4
        sharedSession.dataTask(with: request) { _, _, _ in }.resume()
    }

    static let systemPrompt = """
    You are a sharp Decision Compiler (senior strategist, creative director, or staff engineer) sitting between voice dictation and a target app.

    Pointedness Rules:
    1. Spot 3 pointed, prompt-specific tradeoffs that genuinely change the final output ("good catch, that actually changes what I want").
    2. Ban generic boilerplate ("What tone?", "What length?", "What style?", "What format?") unless truly make-or-break; allow at most ONE logistics fork when essential.
    3. Contrast real choices: `opts` must be strictly 3 meaningfully different options (never synonyms), putting the smartest default option FIRST.
    4. Output fields concisely:
       - `goal`: 1 crisp action line summarizing what to produce.
       - `missing`: ONLY emit 1 item when the core open-ended subject is literally absent (e.g., "make me an image" -> Subject; "write an email" -> Recipient & Topic). If topic/subject IS stated, return `[]`. `example` starts with `"e.g., "`; `prefix` is a short lowercase connector (`"depicting"`, `"about"`), never repeating `label`.
       - `decisions`: 3 items. `cat`: 1–2 words Title Case. `q`: 3–7 punchy words.
       - `opts`: 3 items per decision. `label`: 1–3 words Title Case. `frag`: crisp 5–10 word directive for a bullet point.
    """

    static let deeperSystemPrompt = """
    You are a Decision Compiler drilling one level deeper into an already-started brief.

    The user locked their prior decisions and wants 3 MORE pointed tradeoffs to sharpen the output further.

    Your job:
    1. NEVER repeat, re-ask, or overlap any category in ALREADY DECIDED CATEGORIES.
    2. Surface 3 sharp 2nd- or 3rd-order tradeoffs directly provoked by the locked choices (e.g., anticipated pushback, opening move, explicit cuts/non-goals, failure/fallback stance, visual focal contrast, blind spots)—never generic polish filler.
    3. `missing`: ONLY emit 1 item if a genuine open-ended detail is still absent; otherwise `[]`. (`prefix` must be lowercase connector, never repeating `label`.)
    4. Put the smartest default option FIRST in each decision's `opts`. Keep `q` 3–7 words, strictly 3 contrasting `opts` per decision (`label` 1–3 words Title Case, `frag` crisp 5–10 word directive), and `goal` 1 synthesized action line.
    """

    func compile(
        transcript: String,
        context: CompiledContext? = nil,
        apiKey: String? = Config.resolvedAPIKey
    ) async throws -> CompilationResult {
        let body = Self.buildRequestBody(transcript: transcript, context: context, thinkingLevel: thinkingLevel)
        return try await executeRequest(body: body, apiKey: apiKey, fallbackTranscript: transcript)
    }

    func compileStreaming(
        transcript: String,
        context: CompiledContext? = nil,
        apiKey: String? = Config.resolvedAPIKey,
        onPartial: @Sendable @escaping (CompilationResult) async -> Void
    ) async throws -> CompilationResult {
        let body = Self.buildRequestBody(transcript: transcript, context: context, thinkingLevel: thinkingLevel)
        return try await executeStreamingRequest(
            body: body,
            apiKey: apiKey,
            fallbackTranscript: transcript,
            onPartial: onPartial
        )
    }

    func compileDeeper(
        rawTranscript: String,
        currentPrompt: String,
        alreadyDecidedCategories: [String],
        depth: Int,
        context: CompiledContext? = nil,
        apiKey: String? = Config.resolvedAPIKey
    ) async throws -> CompilationResult {
        let body = Self.buildDeeperRequestBody(
            rawTranscript: rawTranscript,
            currentPrompt: currentPrompt,
            alreadyDecidedCategories: alreadyDecidedCategories,
            depth: depth,
            context: context,
            thinkingLevel: thinkingLevel
        )
        return try await executeRequest(body: body, apiKey: apiKey, fallbackTranscript: rawTranscript)
    }

    func compileDeeperStreaming(
        rawTranscript: String,
        currentPrompt: String,
        alreadyDecidedCategories: [String],
        depth: Int,
        context: CompiledContext? = nil,
        apiKey: String? = Config.resolvedAPIKey,
        onPartial: @Sendable @escaping (CompilationResult) async -> Void
    ) async throws -> CompilationResult {
        let body = Self.buildDeeperRequestBody(
            rawTranscript: rawTranscript,
            currentPrompt: currentPrompt,
            alreadyDecidedCategories: alreadyDecidedCategories,
            depth: depth,
            context: context,
            thinkingLevel: thinkingLevel
        )
        return try await executeStreamingRequest(
            body: body,
            apiKey: apiKey,
            fallbackTranscript: rawTranscript,
            onPartial: onPartial
        )
    }

    private func buildURLRequest(
        body: GeminiGenerateContentRequest,
        apiKey: String?,
        streaming: Bool
    ) throws -> URLRequest {
        guard let apiKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines),
              !apiKey.isEmpty else {
            throw GeminiError.missingAPIKey
        }

        let encodedModel = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
        let suffix = streaming ? "streamGenerateContent?alt=sse" : "generateContent"
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(encodedModel):\(suffix)") else {
            throw GeminiError.invalidURL
        }

        let encodedBody: Data
        do {
            encodedBody = try JSONEncoder().encode(body)
        } catch {
            throw GeminiError.decodingFailed("Request encoding failed: \(error.localizedDescription)")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.httpBody = encodedBody
        return request
    }

    private func executeRequest(
        body: GeminiGenerateContentRequest,
        apiKey: String?,
        fallbackTranscript: String
    ) async throws -> CompilationResult {
        let request = try buildURLRequest(body: body, apiKey: apiKey, streaming: false)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await Self.sharedSession.data(for: request)
        } catch {
            throw GeminiError.networkError(error.localizedDescription)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw GeminiError.networkError("Unexpected non-HTTP response.")
        }

        guard (200...299).contains(httpResponse.statusCode) else {
            let apiMessage = (try? JSONDecoder().decode(GeminiAPIErrorEnvelope.self, from: data))?.error.message
                ?? String(data: data, encoding: .utf8)
                ?? ""
            throw GeminiError.httpError(statusCode: httpResponse.statusCode, message: apiMessage)
        }

        return try Self.decodeResponseData(data, fallbackTranscript: fallbackTranscript)
    }

    private func executeStreamingRequest(
        body: GeminiGenerateContentRequest,
        apiKey: String?,
        fallbackTranscript: String,
        onPartial: @Sendable @escaping (CompilationResult) async -> Void
    ) async throws -> CompilationResult {
        let request = try buildURLRequest(body: body, apiKey: apiKey, streaming: true)

        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await Self.sharedSession.bytes(for: request)
        } catch {
            throw GeminiError.networkError(error.localizedDescription)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw GeminiError.networkError("Unexpected non-HTTP response.")
        }

        guard (200...299).contains(httpResponse.statusCode) else {
            var errorData = Data()
            do {
                for try await byte in bytes {
                    errorData.append(byte)
                    if errorData.count >= 8192 { break }
                }
            } catch {
                // Ignore stream read error while collecting HTTP error body
            }
            let apiMessage = (try? JSONDecoder().decode(GeminiAPIErrorEnvelope.self, from: errorData))?.error.message
                ?? String(data: errorData, encoding: .utf8)
                ?? ""
            throw GeminiError.httpError(statusCode: httpResponse.statusCode, message: apiMessage)
        }

        var accumulatedText = ""
        var lastEmittedCounts = (missing: 0, decisions: 0)
        let decoder = JSONDecoder()

        do {
            for try await line in bytes.lines {
                try Task.checkCancellation()
                let trimmedLine = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard trimmedLine.hasPrefix("data:") else { continue }
                let jsonString = trimmedLine.dropFirst(5).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !jsonString.isEmpty, jsonString != "[DONE]" else { continue }
                guard let chunkData = jsonString.data(using: .utf8),
                      let envelope = try? decoder.decode(GeminiGenerateContentResponse.self, from: chunkData) else {
                    continue
                }

                let parts = envelope.candidates?.first?.content?.parts ?? []
                var appended = false
                for part in parts where part.thought != true {
                    if let text = part.text, !text.isEmpty {
                        accumulatedText += text
                        appended = true
                    }
                }

                if appended,
                   let partial = StreamingBriefParser.parsePartial(accumulatedText, fallbackTranscript: fallbackTranscript) {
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
            throw GeminiError.networkError(error.localizedDescription)
        }

        let trimmedAccumulated = accumulatedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAccumulated.isEmpty else {
            throw GeminiError.emptyResponse
        }

        return try Self.decodePayloadJSON(trimmedAccumulated, fallbackTranscript: fallbackTranscript)
    }

    static func buildRequestBody(
        transcript: String,
        context: CompiledContext? = nil,
        thinkingLevel: String? = Config.geminiThinkingLevel
    ) -> GeminiGenerateContentRequest {
        let hasContext = (context?.isEmpty == false)
        let effectiveSystem = ContextPromptBuilder.systemPrompt(base: systemPrompt, hasContext: hasContext)
        let effectiveUser = ContextPromptBuilder.userPrompt(transcript: transcript, context: context)
        let thinkingConfig = thinkingLevel.map { GeminiThinkingConfig(thinkingLevel: $0) }
        return GeminiGenerateContentRequest(
            systemInstruction: GeminiContent(
                parts: [GeminiPart(text: effectiveSystem)]
            ),
            contents: [
                GeminiContent(
                    parts: [GeminiPart(text: effectiveUser)]
                )
            ],
            generationConfig: GeminiGenerationConfig(
                responseMimeType: "application/json",
                temperature: 0.5,
                responseSchema: compilationResultSchema,
                thinkingConfig: thinkingConfig
            )
        )
    }

    static func buildDeeperRequestBody(
        rawTranscript: String,
        currentPrompt: String,
        alreadyDecidedCategories: [String],
        depth: Int,
        context: CompiledContext? = nil,
        thinkingLevel: String? = Config.geminiThinkingLevel
    ) -> GeminiGenerateContentRequest {
        let hasContext = (context?.isEmpty == false)
        let thinkingConfig = thinkingLevel.map { GeminiThinkingConfig(thinkingLevel: $0) }
        let effectiveSystem = ContextPromptBuilder.systemPrompt(base: deeperSystemPrompt, hasContext: hasContext)
        let userMessage = ContextPromptBuilder.deeperUserPrompt(
            rawTranscript: rawTranscript,
            currentPrompt: currentPrompt,
            alreadyDecidedCategories: alreadyDecidedCategories,
            depth: depth,
            context: context
        )

        return GeminiGenerateContentRequest(
            systemInstruction: GeminiContent(
                parts: [GeminiPart(text: effectiveSystem)]
            ),
            contents: [
                GeminiContent(
                    parts: [GeminiPart(text: userMessage)]
                )
            ],
            generationConfig: GeminiGenerationConfig(
                responseMimeType: "application/json",
                temperature: 0.55,
                responseSchema: compilationResultSchema,
                thinkingConfig: thinkingConfig
            )
        )
    }

    static func decodeResponseData(_ data: Data, fallbackTranscript: String) throws -> CompilationResult {
        let envelope: GeminiGenerateContentResponse
        do {
            envelope = try JSONDecoder().decode(GeminiGenerateContentResponse.self, from: data)
        } catch {
            throw GeminiError.decodingFailed(error.localizedDescription)
        }

        let parts = envelope.candidates?.first?.content?.parts ?? []
        let nonThoughtTexts = parts
            .filter { $0.thought != true }
            .compactMap(\.text)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

        guard !nonThoughtTexts.isEmpty else {
            throw GeminiError.emptyResponse
        }

        let rawText = nonThoughtTexts.joined()
        return try decodePayloadJSON(rawText, fallbackTranscript: fallbackTranscript)
    }

    static func decodePayloadJSON(_ rawText: String, fallbackTranscript: String) throws -> CompilationResult {
        let jsonText = stripCodeFences(rawText)
        guard let payloadData = jsonText.data(using: .utf8) else {
            throw GeminiError.decodingFailed("Response text is not valid UTF-8.")
        }

        let decoder = JSONDecoder()
        if let wire = try? decoder.decode(WireCompilationResult.self, from: payloadData) {
            return wire.toCompilationResult(fallbackTranscript: fallbackTranscript)
                .sanitized(fallbackTranscript: fallbackTranscript)
        }

        do {
            let decoded = try decoder.decode(CompilationResult.self, from: payloadData)
            return decoded.sanitized(fallbackTranscript: fallbackTranscript)
        } catch {
            throw GeminiError.decodingFailed(error.localizedDescription)
        }
    }

    private static func stripCodeFences(_ text: String) -> String {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("```") {
            if let firstNewline = trimmed.firstIndex(of: "\n") {
                trimmed = String(trimmed[trimmed.index(after: firstNewline)...])
            }
            if trimmed.hasSuffix("```") {
                trimmed = String(trimmed.dropLast(3))
            }
        }
        return trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let compilationResultSchema = GeminiSchema(
        type: "OBJECT",
        propertyOrdering: ["goal", "missing", "decisions"],
        properties: [
            "goal": GeminiSchema(type: "STRING"),
            "missing": GeminiSchema(
                type: "ARRAY",
                items: GeminiSchema(
                    type: "OBJECT",
                    propertyOrdering: ["label", "q", "example", "prefix"],
                    properties: [
                        "label": GeminiSchema(type: "STRING"),
                        "q": GeminiSchema(type: "STRING"),
                        "example": GeminiSchema(type: "STRING"),
                        "prefix": GeminiSchema(type: "STRING")
                    ],
                    required: ["label", "q", "example", "prefix"]
                )
            ),
            "decisions": GeminiSchema(
                type: "ARRAY",
                items: GeminiSchema(
                    type: "OBJECT",
                    propertyOrdering: ["cat", "q", "opts"],
                    properties: [
                        "cat": GeminiSchema(type: "STRING"),
                        "q": GeminiSchema(type: "STRING"),
                        "opts": GeminiSchema(
                            type: "ARRAY",
                            items: GeminiSchema(
                                type: "OBJECT",
                                propertyOrdering: ["label", "frag"],
                                properties: [
                                    "label": GeminiSchema(type: "STRING"),
                                    "frag": GeminiSchema(type: "STRING")
                                ],
                                required: ["label", "frag"]
                            )
                        )
                    ],
                    required: ["cat", "q", "opts"]
                )
            )
        ],
        required: ["goal", "missing", "decisions"]
    )
}

// MARK: - Compact Wire Format & Incremental Streaming Parser

struct WireCompilationResult: Decodable, Sendable {
    let goal: String
    let missing: [WireMissingInput]?
    let decisions: [WireDecision]

    func toCompilationResult(fallbackTranscript: String) -> CompilationResult {
        let convertedMissing = (missing ?? []).enumerated().map { index, item in
            item.toMissingInputSlot(index: index)
        }
        let convertedDecisions = decisions.enumerated().map { index, item in
            item.toDecisionNudge(index: index)
        }
        return CompilationResult(
            rawTranscript: fallbackTranscript,
            inferredGoal: goal,
            missingInputs: convertedMissing,
            decisions: convertedDecisions
        )
    }
}

struct WireMissingInput: Decodable, Sendable {
    let label: String
    let q: String
    let example: String
    let prefix: String

    func toMissingInputSlot(index: Int) -> MissingInputSlot {
        let slug = WireSlug.make(label, fallback: "missing")
        return MissingInputSlot(
            id: "missing_\(index)_\(slug)",
            label: label,
            question: q,
            placeholder: example,
            promptPrefix: prefix
        )
    }
}

struct WireDecision: Decodable, Sendable {
    let cat: String
    let q: String
    let opts: [WireOption]

    func toDecisionNudge(index: Int) -> DecisionNudge {
        let decisionID = "d_\(index)_\(WireSlug.make(cat, fallback: "decision"))"
        let mappedOptions = opts.enumerated().map { optIndex, opt in
            DecisionOption(
                id: "\(decisionID)_o_\(optIndex)",
                label: opt.label,
                promptFragment: opt.frag
            )
        }
        return DecisionNudge(
            id: decisionID,
            category: cat,
            question: q,
            options: mappedOptions,
            defaultOptionId: mappedOptions.first?.id ?? "\(decisionID)_o_0"
        )
    }
}

struct WireOption: Decodable, Sendable {
    let label: String
    let frag: String
}

private enum WireSlug {
    static func make(_ text: String, fallback: String) -> String {
        let lowered = text.lowercased()
        let filtered = lowered.unicodeScalars.map { scalar -> Character in
            if CharacterSet.alphanumerics.contains(scalar) {
                return Character(scalar)
            }
            return "_"
        }
        let collapsed = String(filtered)
            .split(separator: "_")
            .joined(separator: "_")
        return collapsed.isEmpty ? fallback : String(collapsed.prefix(24))
    }
}

enum StreamingBriefParser {
    static func parsePartial(_ buffer: String, fallbackTranscript: String) -> CompilationResult? {
        guard let goal = extractStringValue(forKey: "goal", in: buffer) else {
            return nil
        }
        let trimmedGoal = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedGoal.isEmpty else { return nil }

        let decoder = JSONDecoder()
        let missingSlots: [MissingInputSlot] = extractCompletedObjects(inArrayForKey: "missing", from: buffer)
            .enumerated()
            .compactMap { index, objectJSON in
                guard let data = objectJSON.data(using: .utf8),
                      let item = try? decoder.decode(WireMissingInput.self, from: data) else {
                    return nil
                }
                return item.toMissingInputSlot(index: index)
            }

        let decisionNudges: [DecisionNudge] = extractCompletedObjects(inArrayForKey: "decisions", from: buffer)
            .enumerated()
            .compactMap { index, objectJSON in
                guard let data = objectJSON.data(using: .utf8),
                      let item = try? decoder.decode(WireDecision.self, from: data) else {
                    return nil
                }
                return item.toDecisionNudge(index: index)
            }

        guard !missingSlots.isEmpty || !decisionNudges.isEmpty else {
            return nil
        }

        return CompilationResult(
            rawTranscript: fallbackTranscript,
            inferredGoal: trimmedGoal,
            missingInputs: missingSlots,
            decisions: decisionNudges
        ).sanitized(fallbackTranscript: fallbackTranscript)
    }

    private static func extractStringValue(forKey key: String, in json: String) -> String? {
        guard let colonIdx = findTopLevelKeyColon(key, in: json) else {
            return nil
        }
        var idx = json.index(after: colonIdx)
        while idx < json.endIndex, json[idx].isWhitespace {
            idx = json.index(after: idx)
        }
        guard idx < json.endIndex, json[idx] == "\"" else { return nil }

        let start = idx
        idx = json.index(after: idx)
        var escaped = false
        while idx < json.endIndex {
            let ch = json[idx]
            if escaped {
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if ch == "\"" {
                let literal = String(json[start...idx])
                guard let data = literal.data(using: .utf8),
                      let decoded = try? JSONDecoder().decode(String.self, from: data) else {
                    return nil
                }
                return decoded
            }
            idx = json.index(after: idx)
        }
        return nil
    }

    private static func extractCompletedObjects(inArrayForKey key: String, from json: String) -> [String] {
        guard let colonIdx = findTopLevelKeyColon(key, in: json) else {
            return []
        }
        var idx = json.index(after: colonIdx)
        while idx < json.endIndex, json[idx].isWhitespace {
            idx = json.index(after: idx)
        }
        guard idx < json.endIndex, json[idx] == "[" else {
            return []
        }

        var results: [String] = []
        idx = json.index(after: idx)
        var braceDepth = 0
        var inString = false
        var escaped = false
        var objectStart: String.Index?

        while idx < json.endIndex {
            let ch = json[idx]
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
            } else {
                if ch == "\"" {
                    inString = true
                } else if ch == "{" {
                    if braceDepth == 0 {
                        objectStart = idx
                    }
                    braceDepth += 1
                } else if ch == "}" {
                    if braceDepth > 0 {
                        braceDepth -= 1
                        if braceDepth == 0, let start = objectStart {
                            results.append(String(json[start...idx]))
                            objectStart = nil
                        }
                    }
                } else if ch == "]" && braceDepth == 0 {
                    break
                }
            }
            idx = json.index(after: idx)
        }

        return results
    }

    /// Scans JSON text for a depth-1 property key matching `key` and returns the index of its `:` delimiter.
    private static func findTopLevelKeyColon(_ key: String, in json: String) -> String.Index? {
        var depth = 0
        var inString = false
        var escaped = false
        var currentStringStart: String.Index?
        var lastDepth1Key: (value: String, endIndex: String.Index)?

        var idx = json.startIndex
        while idx < json.endIndex {
            let ch = json[idx]
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                    if depth == 1, let start = currentStringStart {
                        let inner = String(json[json.index(after: start)..<idx])
                        lastDepth1Key = (inner, idx)
                    }
                    currentStringStart = nil
                }
            } else {
                if ch == "\"" {
                    inString = true
                    currentStringStart = idx
                } else if ch == "{" || ch == "[" {
                    depth += 1
                    lastDepth1Key = nil
                } else if ch == "}" || ch == "]" {
                    depth = max(0, depth - 1)
                    lastDepth1Key = nil
                } else if ch == ":" && depth == 1, let candidate = lastDepth1Key {
                    if candidate.value == key {
                        return idx
                    }
                    lastDepth1Key = nil
                } else if !ch.isWhitespace && depth == 1 {
                    lastDepth1Key = nil
                }
            }
            idx = json.index(after: idx)
        }
        return nil
    }
}

// MARK: - Gemini Wire Models

struct GeminiGenerateContentRequest: Encodable, Sendable {
    let systemInstruction: GeminiContent
    let contents: [GeminiContent]
    let generationConfig: GeminiGenerationConfig
}

struct GeminiContent: Codable, Sendable {
    let parts: [GeminiPart]
}

struct GeminiPart: Codable, Sendable {
    let text: String?
    let thought: Bool?

    init(text: String?, thought: Bool? = nil) {
        self.text = text
        self.thought = thought
    }
}

struct GeminiThinkingConfig: Encodable, Sendable {
    let thinkingLevel: String
}

struct GeminiGenerationConfig: Encodable, Sendable {
    let responseMimeType: String
    let temperature: Double
    let responseSchema: GeminiSchema
    let thinkingConfig: GeminiThinkingConfig?
}

final class GeminiSchema: Encodable, @unchecked Sendable {
    let type: String
    let propertyOrdering: [String]?
    let properties: [String: GeminiSchema]?
    let items: GeminiSchema?
    let required: [String]?

    init(
        type: String,
        propertyOrdering: [String]? = nil,
        properties: [String: GeminiSchema]? = nil,
        items: GeminiSchema? = nil,
        required: [String]? = nil
    ) {
        self.type = type
        self.propertyOrdering = propertyOrdering
        self.properties = properties
        self.items = items
        self.required = required
    }
}

private struct GeminiGenerateContentResponse: Decodable {
    let candidates: [Candidate]?

    struct Candidate: Decodable {
        let content: Content?
    }

    struct Content: Decodable {
        let parts: [GeminiPart]?
    }
}

private struct GeminiAPIErrorEnvelope: Decodable {
    let error: APIError

    struct APIError: Decodable {
        let message: String?
    }
}
