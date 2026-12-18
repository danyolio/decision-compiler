import Foundation

enum LLMProvider: String, CaseIterable, Identifiable, Sendable {
    case gemini
    case openai
    case claude

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .gemini: return "Gemini"
        case .openai: return "OpenAI / Codex"
        case .claude: return "Claude"
        }
    }

    var envVarName: String {
        switch self {
        case .gemini: return "GEMINI_API_KEY"
        case .openai: return "OPENAI_API_KEY"
        case .claude: return "ANTHROPIC_API_KEY"
        }
    }

    var keyPlaceholder: String {
        switch self {
        case .gemini: return "AIza... or AQ...."
        case .openai: return "sk-..."
        case .claude: return "sk-ant-..."
        }
    }

    var recommendedPreset: ModelPreset {
        switch self {
        case .gemini: return .geminiFlashLite
        case .openai: return .openaiGPT54Mini
        case .claude: return .claudeHaiku55
        }
    }

    var recommendedNote: String {
        switch self {
        case .gemini: return "Recommended: Gemini 3.5 Flash-Lite (fastest · ~2s)"
        case .openai: return "Recommended: GPT-5.4 Mini (snappy & sharp; or GPT-5.3 Codex)"
        case .claude: return "Recommended: Claude Haiku 5.5 (fastest · crisp JSON)"
        }
    }

    func prewarmConnection() {
        switch self {
        case .gemini:
            GeminiService.prewarmConnection()
        case .openai:
            OpenAIService.prewarmConnection()
        case .claude:
            ClaudeService.prewarmConnection()
        }
    }
}

enum ModelPreset: String, CaseIterable, Identifiable, Sendable {
    // Gemini
    case geminiFlashLite = "gemini-3.5-flash-lite"
    case geminiFlash38 = "gemini-3.8-flash"
    case geminiNeon = "gemini-4-neon"

    // OpenAI / Codex
    case openaiGPT54Mini = "gpt-5.4-mini"
    case openaiGPT54Nano = "gpt-5.4-nano"
    case openaiCodex = "gpt-5.3-codex"

    // Claude
    case claudeHaiku55 = "claude-haiku-5-5"
    case claudeSonnet55 = "claude-sonnet-5-5"

    // Local Subscription CLIs (No API Key Required)
    case claudeSubscription = "cli:claude"
    case codexSubscription = "cli:codex"
    case geminiSubscription = "cli:gemini"

    // Local Open-Weight Server (Ollama / LM Studio / mlx_lm)
    case localModel = "local:custom"

    var id: String { rawValue }
    var modelId: String { rawValue }

    var subscriptionCLI: SubscriptionCLI? {
        switch self {
        case .claudeSubscription: return .claude
        case .codexSubscription: return .codex
        case .geminiSubscription: return .gemini
        default: return nil
        }
    }

    var isSubscriptionPreset: Bool {
        subscriptionCLI != nil
    }

    var isLocalModelPreset: Bool {
        self == .localModel
    }

    var provider: LLMProvider {
        switch self {
        case .geminiFlashLite, .geminiFlash38, .geminiNeon, .geminiSubscription, .localModel:
            return .gemini
        case .openaiGPT54Mini, .openaiGPT54Nano, .openaiCodex, .codexSubscription:
            return .openai
        case .claudeHaiku55, .claudeSonnet55, .claudeSubscription:
            return .claude
        }
    }

    var thinkingLevel: String? {
        switch self {
        case .geminiFlashLite: return nil
        case .geminiFlash38, .geminiNeon: return "LOW"
        default: return nil
        }
    }

    var reasoningEffort: String? {
        effectiveReasoningEffort(hasContext: false)
    }

    func effectiveReasoningEffort(hasContext: Bool) -> String? {
        switch self {
        case .openaiGPT54Mini, .openaiCodex:
            return hasContext ? "medium" : "low"
        default:
            return nil
        }
    }

    /// Deeper reasoning model chosen automatically when Markdown or GitHub context is attached.
    var nuancedContextPreset: ModelPreset {
        switch self {
        case .geminiFlashLite:
            return .geminiFlash38
        case .claudeHaiku55:
            return .claudeSonnet55
        case .openaiGPT54Nano:
            return .openaiGPT54Mini
        default:
            return self
        }
    }

    /// Human-readable description of what attaching context upgrades this preset to, or nil if unchanged.
    var contextUpgradeDescription: String? {
        let target = nuancedContextPreset
        if target != self {
            return target.shortLabel
        }
        switch self {
        case .claudeSubscription:
            return "Claude Sub (Sonnet)"
        case .codexSubscription:
            return "Codex Sub (Med)"
        case .openaiGPT54Mini, .openaiCodex:
            return "\(shortLabel) (Med)"
        default:
            return nil
        }
    }

    var shortLabel: String {
        switch self {
        case .geminiFlashLite: return "3.5 Flash-Lite"
        case .geminiFlash38: return "3.8 Flash"
        case .geminiNeon: return "4 Neon"
        case .openaiGPT54Mini: return "GPT-5.4 Mini"
        case .openaiGPT54Nano: return "GPT-5.4 Nano"
        case .openaiCodex: return "GPT-5.3 Codex"
        case .claudeHaiku55: return "Haiku 5.5"
        case .claudeSonnet55: return "Sonnet 5.5"
        case .claudeSubscription: return "Claude Sub"
        case .codexSubscription: return "Codex Sub"
        case .geminiSubscription: return "Gemini Sub"
        case .localModel: return "Local Model"
        }
    }

    var menuLabel: String {
        switch self {
        case .geminiFlashLite: return "Gemini 3.5 Flash-Lite (Recommended · ~2s)"
        case .geminiFlash38: return "Gemini 3.8 Flash (Balanced · ~4s)"
        case .geminiNeon: return "Gemini 4 Neon (Deep · ~13s)"
        case .openaiGPT54Mini: return "GPT-5.4 Mini (Recommended · Fast & Sharp)"
        case .openaiGPT54Nano: return "GPT-5.4 Nano (Ultra-Fast)"
        case .openaiCodex: return "GPT-5.3 Codex (Deep Coding)"
        case .claudeHaiku55: return "Claude Haiku 5.5 (Recommended · Fastest)"
        case .claudeSonnet55: return "Claude Sonnet 5.5 (Deeper)"
        case .claudeSubscription: return "Claude Subscription (via claude CLI)"
        case .codexSubscription: return "ChatGPT / Codex Subscription (via codex CLI)"
        case .geminiSubscription: return "Gemini Subscription (via gemini CLI)"
        case .localModel: return "Local Model (Ollama / LM Studio · Free)"
        }
    }

    static func presets(for provider: LLMProvider) -> [ModelPreset] {
        allCases.filter { !$0.isSubscriptionPreset && !$0.isLocalModelPreset && $0.provider == provider }
    }

    static var subscriptionPresets: [ModelPreset] {
        [.claudeSubscription, .codexSubscription, .geminiSubscription]
    }
}

enum APIKeyStore {
    private static func defaultsKey(for provider: LLMProvider) -> String {
        "DecisionCompiler.APIKey.\(provider.rawValue)"
    }

    static func savedInAppKey(for provider: LLMProvider, defaults: UserDefaults = .standard) -> String {
        defaults.string(forKey: defaultsKey(for: provider))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    static func setSavedKey(_ key: String, for provider: LLMProvider, defaults: UserDefaults = .standard) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            defaults.removeObject(forKey: defaultsKey(for: provider))
        } else {
            defaults.set(trimmed, forKey: defaultsKey(for: provider))
        }
    }

    static func resolvedKey(
        for provider: LLMProvider,
        defaults: UserDefaults = .standard,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String? {
        let saved = savedInAppKey(for: provider, defaults: defaults)
        if !saved.isEmpty {
            return saved
        }

        if let envKey = environment[provider.envVarName]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !envKey.isEmpty {
            return envKey
        }

        if provider == .gemini, let configKey = Config.resolvedAPIKey {
            return configKey
        }

        return nil
    }

    static func keySourceDescription(
        for provider: LLMProvider,
        defaults: UserDefaults = .standard,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String? {
        if !savedInAppKey(for: provider, defaults: defaults).isEmpty {
            return "Saved in app"
        }
        if let envKey = environment[provider.envVarName]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !envKey.isEmpty {
            return "From \(provider.envVarName)"
        }
        if provider == .gemini && Config.hasConfiguredAPIKey {
            return "From Config.swift"
        }
        return nil
    }

    static func hasKey(for provider: LLMProvider, defaults: UserDefaults = .standard) -> Bool {
        resolvedKey(for: provider, defaults: defaults) != nil
    }

    static func hasAnyConfiguredKey(defaults: UserDefaults = .standard) -> Bool {
        LLMProvider.allCases.contains { hasKey(for: $0, defaults: defaults) }
    }

    static func defaultPresetForAvailableKeys(defaults: UserDefaults = .standard) -> ModelPreset {
        for provider in LLMProvider.allCases {
            if hasKey(for: provider, defaults: defaults) {
                return provider.recommendedPreset
            }
        }
        return .geminiFlashLite
    }
}

enum LLMServiceRouter {
    static func compileStreaming(
        preset: ModelPreset,
        transcript: String,
        context: CompiledContext? = nil,
        localConfig: LocalModelConfig? = nil,
        apiKey: String?,
        onPartial: @Sendable @escaping (CompilationResult) async -> Void
    ) async throws -> CompilationResult {
        if preset.isLocalModelPreset {
            let service = LocalModelService(config: localConfig ?? LocalModelConfig())
            return try await service.compileStreaming(transcript: transcript, context: context, onPartial: onPartial)
        }
        let hasContext = (context?.isEmpty == false)
        if let cli = preset.subscriptionCLI {
            return try await SubscriptionCLIService(cli: cli).compile(transcript: transcript, context: context)
        }
        switch preset.provider {
        case .gemini:
            let service = GeminiService(model: preset.modelId, thinkingLevel: preset.thinkingLevel)
            return try await service.compileStreaming(transcript: transcript, context: context, apiKey: apiKey, onPartial: onPartial)
        case .openai:
            let service = OpenAIService(model: preset.modelId, reasoningEffort: preset.effectiveReasoningEffort(hasContext: hasContext))
            return try await service.compileStreaming(transcript: transcript, context: context, apiKey: apiKey, onPartial: onPartial)
        case .claude:
            let service = ClaudeService(model: preset.modelId)
            return try await service.compileStreaming(transcript: transcript, context: context, apiKey: apiKey, onPartial: onPartial)
        }
    }

    static func compileDeeperStreaming(
        preset: ModelPreset,
        rawTranscript: String,
        currentPrompt: String,
        alreadyDecidedCategories: [String],
        depth: Int,
        context: CompiledContext? = nil,
        localConfig: LocalModelConfig? = nil,
        apiKey: String?,
        onPartial: @Sendable @escaping (CompilationResult) async -> Void
    ) async throws -> CompilationResult {
        if preset.isLocalModelPreset {
            let service = LocalModelService(config: localConfig ?? LocalModelConfig())
            return try await service.compileDeeperStreaming(
                rawTranscript: rawTranscript,
                currentPrompt: currentPrompt,
                alreadyDecidedCategories: alreadyDecidedCategories,
                depth: depth,
                context: context,
                onPartial: onPartial
            )
        }
        let hasContext = (context?.isEmpty == false)
        if let cli = preset.subscriptionCLI {
            return try await SubscriptionCLIService(cli: cli).compileDeeper(
                rawTranscript: rawTranscript,
                currentPrompt: currentPrompt,
                alreadyDecidedCategories: alreadyDecidedCategories,
                depth: depth,
                context: context
            )
        }
        switch preset.provider {
        case .gemini:
            let service = GeminiService(model: preset.modelId, thinkingLevel: preset.thinkingLevel)
            return try await service.compileDeeperStreaming(
                rawTranscript: rawTranscript,
                currentPrompt: currentPrompt,
                alreadyDecidedCategories: alreadyDecidedCategories,
                depth: depth,
                context: context,
                apiKey: apiKey,
                onPartial: onPartial
            )
        case .openai:
            let service = OpenAIService(model: preset.modelId, reasoningEffort: preset.effectiveReasoningEffort(hasContext: hasContext))
            return try await service.compileDeeperStreaming(
                rawTranscript: rawTranscript,
                currentPrompt: currentPrompt,
                alreadyDecidedCategories: alreadyDecidedCategories,
                depth: depth,
                context: context,
                apiKey: apiKey,
                onPartial: onPartial
            )
        case .claude:
            let service = ClaudeService(model: preset.modelId)
            return try await service.compileDeeperStreaming(
                rawTranscript: rawTranscript,
                currentPrompt: currentPrompt,
                alreadyDecidedCategories: alreadyDecidedCategories,
                depth: depth,
                context: context,
                apiKey: apiKey,
                onPartial: onPartial
            )
        }
    }
}
