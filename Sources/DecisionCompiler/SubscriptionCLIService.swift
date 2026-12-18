import Foundation

enum SubscriptionCLI: String, CaseIterable, Identifiable, Sendable {
    case claude
    case codex
    case gemini

    var id: String { rawValue }

    var cliName: String {
        switch self {
        case .claude: return "claude"
        case .codex: return "codex"
        case .gemini: return "gemini"
        }
    }

    var displayName: String {
        switch self {
        case .claude: return "Claude Subscription"
        case .codex: return "ChatGPT / Codex Subscription"
        case .gemini: return "Gemini Subscription"
        }
    }

    var shortLabel: String {
        switch self {
        case .claude: return "Claude Sub"
        case .codex: return "Codex Sub"
        case .gemini: return "Gemini Sub"
        }
    }

    var installHint: String {
        switch self {
        case .claude: return "claude"
        case .codex: return "codex login"
        case .gemini: return "gemini"
        }
    }
}

enum SubscriptionCLIError: LocalizedError, Equatable, Sendable {
    case notInstalled(SubscriptionCLI)
    case executionFailed(SubscriptionCLI, exitCode: Int32, detail: String)
    case emptyOutput(SubscriptionCLI)

    var errorDescription: String? {
        switch self {
        case let .notInstalled(cli):
            return "'\(cli.cliName)' CLI not found. Install it and sign in (`\(cli.installHint)`)."
        case let .executionFailed(cli, exitCode, detail):
            let short = detail.trimmingCharacters(in: .whitespacesAndNewlines)
            if short.isEmpty {
                return "\(cli.displayName) CLI exited with code \(exitCode)."
            }
            return "\(cli.displayName) error: \(short.prefix(140))"
        case let .emptyOutput(cli):
            return "\(cli.displayName) CLI returned no usable output."
        }
    }
}

struct SubscriptionCLIService: Sendable {
    let cli: SubscriptionCLI

    init(cli: SubscriptionCLI) {
        self.cli = cli
    }

    // MARK: - CLI Discovery

    static func executablePath(
        for cli: SubscriptionCLI,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default
    ) -> String? {
        let name = cli.cliName
        let home = fileManager.homeDirectoryForCurrentUser.path
        var candidates = [
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
            "\(home)/.local/bin/\(name)",
            "\(home)/.npm-global/bin/\(name)",
            "/usr/bin/\(name)"
        ]

        if let pathEnv = environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                let candidate = "\(dir)/\(name)"
                if !candidates.contains(candidate) {
                    candidates.append(candidate)
                }
            }
        }

        return candidates.first(where: { fileManager.isExecutableFile(atPath: $0) })
    }

    static func isInstalled(_ cli: SubscriptionCLI) -> Bool {
        executablePath(for: cli) != nil
    }

    static func augmentedEnvironment(
        base: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default
    ) -> [String: String] {
        var env = base
        let home = fileManager.homeDirectoryForCurrentUser.path
        let extraPaths = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(home)/.local/bin",
            "\(home)/.npm-global/bin"
        ]
        let existing = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        let combined = (extraPaths + existing.split(separator: ":").map(String.init))
            .reduce(into: [String]()) { result, entry in
                if !entry.isEmpty && !result.contains(entry) {
                    result.append(entry)
                }
            }
        env["PATH"] = combined.joined(separator: ":")
        return env
    }

    // MARK: - Compilation Entrypoints

    func compile(transcript: String, context: CompiledContext? = nil) async throws -> CompilationResult {
        let hasContext = (context?.isEmpty == false)
        return try await runCLI(
            systemPrompt: ContextPromptBuilder.systemPrompt(base: GeminiService.systemPrompt, hasContext: hasContext),
            userPrompt: ContextPromptBuilder.userPrompt(transcript: transcript, context: context),
            fallbackTranscript: transcript,
            hasContext: hasContext
        )
    }

    func compileDeeper(
        rawTranscript: String,
        currentPrompt: String,
        alreadyDecidedCategories: [String],
        depth: Int,
        context: CompiledContext? = nil
    ) async throws -> CompilationResult {
        let hasContext = (context?.isEmpty == false)
        let userMessage = ContextPromptBuilder.deeperUserPrompt(
            rawTranscript: rawTranscript,
            currentPrompt: currentPrompt,
            alreadyDecidedCategories: alreadyDecidedCategories,
            depth: depth,
            context: context
        )
        return try await runCLI(
            systemPrompt: ContextPromptBuilder.systemPrompt(base: GeminiService.deeperSystemPrompt, hasContext: hasContext),
            userPrompt: userMessage,
            fallbackTranscript: rawTranscript,
            hasContext: hasContext
        )
    }

    // MARK: - Argument Builders

    static func compactSchemaJSONString() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(OpenAIService.strictBriefSchema),
              let string = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return string
    }

    static func buildClaudeArguments(
        systemPrompt: String,
        userPrompt: String,
        hasContext: Bool = false,
        schemaJSON: String = compactSchemaJSONString()
    ) -> [String] {
        // Never pass `--bare`, as `--bare` disables subscription OAuth/Keychain login.
        [
            "-p",
            "--output-format", "json",
            "--json-schema", schemaJSON,
            "--system-prompt", systemPrompt,
            "--tools", "",
            "--no-session-persistence",
            "--effort", hasContext ? "medium" : "low",
            "--model", hasContext ? "sonnet" : "haiku",
            userPrompt
        ]
    }

    static func buildCodexArguments(
        systemPrompt: String,
        userPrompt: String,
        schemaFilePath: String,
        outputFilePath: String,
        hasContext: Bool = false
    ) -> [String] {
        let combinedPrompt = """
        \(systemPrompt)

        USER REQUEST:
        \(userPrompt)
        """
        return [
            "exec",
            "--ephemeral",
            "--skip-git-repo-check",
            "--sandbox", "read-only",
            "--output-schema", schemaFilePath,
            "-o", outputFilePath,
            "--color", "never",
            "-c", hasContext ? "model_reasoning_effort=\"medium\"" : "model_reasoning_effort=\"low\"",
            combinedPrompt
        ]
    }

    static func buildGeminiArguments(
        systemPrompt: String,
        userPrompt: String
    ) -> [String] {
        let combinedPrompt = """
        \(systemPrompt)

        Return strictly valid JSON (no markdown fences) matching this exact compact structure:
        {"goal": "<string>", "missing": [{"label": "<string>", "q": "<string>", "example": "<string>", "prefix": "<string>"}], "decisions": [{"cat": "<string>", "q": "<string>", "opts": [{"label": "<string>", "frag": "<string>"}]}]}

        USER REQUEST:
        \(userPrompt)
        """
        return [
            "-p", combinedPrompt,
            "--output-format", "json",
            "--approval-mode", "plan"
        ]
    }

    // MARK: - Output Parsing

    static func parseCLIOutput(
        _ rawOutput: String,
        cli: SubscriptionCLI,
        fallbackTranscript: String
    ) throws -> CompilationResult {
        let trimmed = rawOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SubscriptionCLIError.emptyOutput(cli)
        }

        switch cli {
        case .claude:
            if let envelopeData = extractJSONObjectSlice(from: trimmed)?.data(using: .utf8),
               let envelope = try? JSONDecoder().decode(ClaudeCLIEnvelope.self, from: envelopeData) {
                if envelope.is_error == true {
                    let msg = envelope.result ?? "Claude CLI reported an error."
                    throw SubscriptionCLIError.executionFailed(.claude, exitCode: 1, detail: msg)
                }
                if let structured = envelope.structured_output {
                    return structured.toCompilationResult(fallbackTranscript: fallbackTranscript)
                        .sanitized(fallbackTranscript: fallbackTranscript)
                }
                if let resultText = envelope.result,
                   !resultText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return try GeminiService.decodePayloadJSON(resultText, fallbackTranscript: fallbackTranscript)
                }
            }
            return try GeminiService.decodePayloadJSON(trimmed, fallbackTranscript: fallbackTranscript)

        case .codex:
            return try GeminiService.decodePayloadJSON(trimmed, fallbackTranscript: fallbackTranscript)

        case .gemini:
            if let envelopeData = extractJSONObjectSlice(from: trimmed)?.data(using: .utf8),
               let envelope = try? JSONDecoder().decode(GeminiCLIEnvelope.self, from: envelopeData),
               let responseText = envelope.response,
               !responseText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return try GeminiService.decodePayloadJSON(responseText, fallbackTranscript: fallbackTranscript)
            }
            return try GeminiService.decodePayloadJSON(trimmed, fallbackTranscript: fallbackTranscript)
        }
    }

    private static func extractJSONObjectSlice(from text: String) -> String? {
        guard let firstBrace = text.firstIndex(of: "{"),
              let lastBrace = text.lastIndex(of: "}"),
              firstBrace <= lastBrace else {
            return nil
        }
        return String(text[firstBrace...lastBrace])
    }

    // MARK: - Process Runner

    private func runCLI(
        systemPrompt: String,
        userPrompt: String,
        fallbackTranscript: String,
        hasContext: Bool = false
    ) async throws -> CompilationResult {
        guard let executablePath = Self.executablePath(for: cli) else {
            throw SubscriptionCLIError.notInstalled(cli)
        }

        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DecisionCompilerCLI-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workDir) }

        let codexSchemaURL = workDir.appendingPathComponent("schema.json")
        let codexOutputURL = workDir.appendingPathComponent("output.json")

        let arguments: [String]
        switch cli {
        case .claude:
            arguments = Self.buildClaudeArguments(
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                hasContext: hasContext
            )
        case .codex:
            let schemaData = Data(Self.compactSchemaJSONString().utf8)
            try schemaData.write(to: codexSchemaURL)
            arguments = Self.buildCodexArguments(
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                schemaFilePath: codexSchemaURL.path,
                outputFilePath: codexOutputURL.path,
                hasContext: hasContext
            )
        case .gemini:
            arguments = Self.buildGeminiArguments(systemPrompt: systemPrompt, userPrompt: userPrompt)
        }

        let result = try await Self.executeProcess(
            executablePath: executablePath,
            arguments: arguments,
            environment: Self.augmentedEnvironment(),
            workingDirectory: workDir
        )

        try Task.checkCancellation()

        if result.exitCode != 0 {
            let detail = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? result.stdout
                : result.stderr
            throw SubscriptionCLIError.executionFailed(cli, exitCode: result.exitCode, detail: detail)
        }

        if cli == .codex,
           let fileText = try? String(contentsOf: codexOutputURL, encoding: .utf8),
           !fileText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return try Self.parseCLIOutput(fileText, cli: .codex, fallbackTranscript: fallbackTranscript)
        }

        return try Self.parseCLIOutput(result.stdout, cli: cli, fallbackTranscript: fallbackTranscript)
    }

    private struct ProcessOutput: Sendable {
        let exitCode: Int32
        let stdout: String
        let stderr: String
    }

    private final class LockedProcessRef: @unchecked Sendable {
        private let lock = NSLock()
        private var process: Process?

        func set(_ process: Process?) {
            lock.lock()
            self.process = process
            lock.unlock()
        }

        func terminate() {
            lock.lock()
            let current = process
            lock.unlock()
            if let current, current.isRunning {
                current.terminate()
            }
        }
    }

    private final class LockedDataBox: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()

        func set(_ newData: Data) {
            lock.lock()
            data = newData
            lock.unlock()
        }

        func value() -> Data {
            lock.lock()
            let copy = data
            lock.unlock()
            return copy
        }
    }

    private static func executeProcess(
        executablePath: String,
        arguments: [String],
        environment: [String: String],
        workingDirectory: URL
    ) async throws -> ProcessOutput {
        let processRef = LockedProcessRef()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: executablePath)
                    process.arguments = arguments
                    process.environment = environment
                    process.currentDirectoryURL = workingDirectory
                    process.standardInput = FileHandle.nullDevice

                    let stdoutPipe = Pipe()
                    let stderrPipe = Pipe()
                    process.standardOutput = stdoutPipe
                    process.standardError = stderrPipe

                    processRef.set(process)

                    do {
                        try process.run()
                    } catch {
                        processRef.set(nil)
                        continuation.resume(throwing: error)
                        return
                    }

                    let outBox = LockedDataBox()
                    let errBox = LockedDataBox()
                    let readGroup = DispatchGroup()

                    readGroup.enter()
                    DispatchQueue.global(qos: .userInitiated).async {
                        let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                        outBox.set(data)
                        readGroup.leave()
                    }

                    readGroup.enter()
                    DispatchQueue.global(qos: .userInitiated).async {
                        let data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                        errBox.set(data)
                        readGroup.leave()
                    }

                    process.waitUntilExit()
                    readGroup.wait()
                    processRef.set(nil)

                    let stdoutStr = String(data: outBox.value(), encoding: .utf8) ?? ""
                    let stderrStr = String(data: errBox.value(), encoding: .utf8) ?? ""
                    continuation.resume(returning: ProcessOutput(
                        exitCode: process.terminationStatus,
                        stdout: stdoutStr,
                        stderr: stderrStr
                    ))
                }
            }
        } onCancel: {
            processRef.terminate()
        }
    }
}

private struct ClaudeCLIEnvelope: Decodable {
    let is_error: Bool?
    let result: String?
    let structured_output: WireCompilationResult?
}

private struct GeminiCLIEnvelope: Decodable {
    let response: String?
}
