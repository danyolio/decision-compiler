import AppKit
import Foundation
import Observation

@MainActor
@Observable
final class AppState {
    enum Stage: Equatable {
        case input
        case compiling
        case brief
    }

    enum TriggerMode: String, CaseIterable, Sendable {
        case manual
        case auto

        var label: String {
            switch self {
            case .manual: return "Manual"
            case .auto: return "Auto"
            }
        }
    }

    enum ClipboardAutoCaptureMode: String, CaseIterable, Identifiable, Sendable {
        case automatic
        case alwaysOn
        case off

        var id: String { rawValue }

        var label: String {
            switch self {
            case .automatic: return "Auto (Fallback)"
            case .alwaysOn: return "Always On"
            case .off: return "Off"
            }
        }
    }

    private enum DefaultsKeys {
        static let triggerMode = "DecisionCompiler.TriggerMode"
        static let modelPreset = "DecisionCompiler.ModelPreset"
        static let clipboardAutoCapture = "DecisionCompiler.ClipboardAutoCaptureMode"
        static let autoUpgradeModelForContext = "DecisionCompiler.AutoUpgradeModelForContext"
        static let contextModelOverride = "DecisionCompiler.ContextModelOverride"
        static let localModelRuntime = "DecisionCompiler.LocalModelRuntime"
        static let localModelBaseURL = "DecisionCompiler.LocalModelBaseURL"
        static let localModelName = "DecisionCompiler.LocalModelName"
    }

    private let usePersistence: Bool

    struct DepthSnapshot: Equatable, Sendable {
        let result: CompilationResult
        let selectedOptions: [String: String]
        let filledInputs: [String: String]
        let customInputs: [String: String]
        let lockedDecisions: [LockedDecision]
    }

    var stage: Stage = .input
    var transcript: String = ""
    var compilationResult: CompilationResult?
    var selectedOptions: [String: String] = [:]
    var depthHistory: [DepthSnapshot] = []
    var lockedDecisions: [LockedDecision] = []
    var isGoingDeeper: Bool = false
    var focusedDecisionIndex: Int = 0

    var currentDepth: Int {
        depthHistory.count + 1
    }

    var canGoBackDepth: Bool {
        !depthHistory.isEmpty
    }
    var useMockMode: Bool = !APIKeyStore.hasAnyConfiguredKey()
    var selectedModelPreset: ModelPreset = APIKeyStore.defaultPresetForAvailableKeys() {
        didSet {
            if usePersistence {
                UserDefaults.standard.set(selectedModelPreset.rawValue, forKey: DefaultsKeys.modelPreset)
            }
        }
    }
    var isShowingAPIKeysSheet: Bool = false
    var isShowingContextSheet: Bool = false
    var isShowingHistorySheet: Bool = false
    var isLoadingContext: Bool = false
    var contextErrorMessage: String? = nil
    var contextSources: [ContextSource] = []
    var promptHistory: [PromptHistoryEntry] = []
    private var activeHistoryEntryID: UUID? = nil
    var autoUpgradeModelForContext: Bool = true {
        didSet {
            if usePersistence {
                UserDefaults.standard.set(autoUpgradeModelForContext, forKey: DefaultsKeys.autoUpgradeModelForContext)
            }
        }
    }
    var contextModelOverride: ModelPreset? = nil {
        didSet {
            if usePersistence {
                if let raw = contextModelOverride?.rawValue {
                    UserDefaults.standard.set(raw, forKey: DefaultsKeys.contextModelOverride)
                } else {
                    UserDefaults.standard.removeObject(forKey: DefaultsKeys.contextModelOverride)
                }
            }
        }
    }
    var localModelRuntime: LocalRuntimeKind = .ollama {
        didSet {
            if usePersistence {
                UserDefaults.standard.set(localModelRuntime.rawValue, forKey: DefaultsKeys.localModelRuntime)
            }
        }
    }
    var localModelBaseURL: String = LocalRuntimeKind.ollama.defaultBaseURL {
        didSet {
            if usePersistence {
                UserDefaults.standard.set(localModelBaseURL, forKey: DefaultsKeys.localModelBaseURL)
            }
        }
    }
    var localModelName: String = "gemma3:12b" {
        didSet {
            if usePersistence {
                UserDefaults.standard.set(localModelName, forKey: DefaultsKeys.localModelName)
            }
        }
    }
    var discoveredLocalModels: [LocalModelOption] = []
    var isDiscoveringLocalModels: Bool = false
    var apiKeyVersion: Int = 0
    var errorMessage: String?
    var statusToast: String?
    var focusRequestID: UUID = UUID()
    var missingInputFocusID: UUID = UUID()
    var customFocusRequestID: UUID = UUID()
    var customFocusTargetDecisionID: String? = nil
    var activeCustomFocusDecisionID: String? = nil
    var revealID: UUID = UUID()
    var accessibilityGranted: Bool = false
    var cubePulseCount: Int = 0
    var isRecompilingInPlace: Bool = false
    var isStreamingDecisions: Bool = false
    var triggerMode: TriggerMode = .manual {
        didSet {
            if usePersistence {
                UserDefaults.standard.set(triggerMode.rawValue, forKey: DefaultsKeys.triggerMode)
            }
        }
    }
    var clipboardAutoCaptureMode: ClipboardAutoCaptureMode = .automatic {
        didSet {
            if usePersistence {
                UserDefaults.standard.set(clipboardAutoCaptureMode.rawValue, forKey: DefaultsKeys.clipboardAutoCapture)
            }
        }
    }
    var detectedDictationSources: [String] = []
    var isEditingExistingTranscript: Bool = false
    var filledInputs: [String: String] = [:]
    var customInputs: [String: String] = [:]

    init(usePersistence: Bool = true) {
        self.usePersistence = usePersistence
        if usePersistence {
            if let savedTrigger = UserDefaults.standard.string(forKey: DefaultsKeys.triggerMode),
               let parsedTrigger = TriggerMode(rawValue: savedTrigger) {
                self.triggerMode = parsedTrigger
            }
            if let savedClipCapture = UserDefaults.standard.string(forKey: DefaultsKeys.clipboardAutoCapture),
               let parsedClipCapture = ClipboardAutoCaptureMode(rawValue: savedClipCapture) {
                self.clipboardAutoCaptureMode = parsedClipCapture
            }
            if let savedPreset = UserDefaults.standard.string(forKey: DefaultsKeys.modelPreset),
               let parsedPreset = ModelPreset(rawValue: savedPreset) {
                self.selectedModelPreset = parsedPreset
            }
            if UserDefaults.standard.object(forKey: DefaultsKeys.autoUpgradeModelForContext) != nil {
                self.autoUpgradeModelForContext = UserDefaults.standard.bool(forKey: DefaultsKeys.autoUpgradeModelForContext)
            }
            if let savedContextOverride = UserDefaults.standard.string(forKey: DefaultsKeys.contextModelOverride),
               let parsedContextOverride = ModelPreset(rawValue: savedContextOverride) {
                self.contextModelOverride = parsedContextOverride
            }
            if let savedRuntime = UserDefaults.standard.string(forKey: DefaultsKeys.localModelRuntime),
               let parsedRuntime = LocalRuntimeKind(rawValue: savedRuntime) {
                self.localModelRuntime = parsedRuntime
                self.localModelBaseURL = parsedRuntime.defaultBaseURL
            }
            if let savedBaseURL = UserDefaults.standard.string(forKey: DefaultsKeys.localModelBaseURL),
               !savedBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                self.localModelBaseURL = savedBaseURL
            }
            if let savedLocalModel = UserDefaults.standard.string(forKey: DefaultsKeys.localModelName) {
                self.localModelName = savedLocalModel
            }
            self.contextSources = Self.loadPersistedContextSources()
            self.promptHistory = PromptHistoryStore.load()
            if selectedModelPreset.isLocalModelPreset,
               !localModelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                self.useMockMode = false
            } else if let cli = selectedModelPreset.subscriptionCLI, SubscriptionCLIService.isInstalled(cli) {
                self.useMockMode = false
            } else {
                if !APIKeyStore.hasKey(for: selectedModelPreset.provider) && APIKeyStore.hasAnyConfiguredKey() {
                    self.selectedModelPreset = APIKeyStore.defaultPresetForAvailableKeys()
                }
                self.useMockMode = !APIKeyStore.hasAnyConfiguredKey()
            }
        } else {
            self.useMockMode = Config.defaultUseMockMode
            self.selectedModelPreset = .geminiFlashLite
        }
    }

    var isAutoMode: Bool {
        triggerMode == .auto
    }

    func shouldUseBackgroundClipboardCapture(hasNativeWatcher: Bool) -> Bool {
        switch clipboardAutoCaptureMode {
        case .automatic:
            return !hasNativeWatcher
        case .alwaysOn:
            return true
        case .off:
            return false
        }
    }

    var isCompiling: Bool {
        stage == .compiling || isRecompilingInPlace || isStreamingDecisions
    }

    var showFullCompilingOverlay: Bool {
        (stage == .compiling || isRecompilingInPlace) && !isStreamingDecisions
    }

    private var compileTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var autoCompileDebounceTask: Task<Void, Never>?

    var onStageLayoutChange: ((Stage) -> Void)?
    var onPasteAndDismiss: ((String) -> Void)?
    var onCancelAndDismiss: (() -> Void)?
    var onWriteClipboard: ((String) -> Void)?
    var onRequestClipboardPaste: (() -> Void)?

    var localModelConfig: LocalModelConfig {
        LocalModelConfig(
            runtime: localModelRuntime,
            baseURL: localModelBaseURL,
            modelName: localModelName
        )
    }

    var activeCompilerLabel: String {
        if useMockMode {
            return "Mock"
        }
        let effective = effectiveModelPreset()
        if effective.isLocalModelPreset {
            return LocalModelOption.shortDisplayName(for: localModelName)
        }
        return effective.shortLabel
    }

    var hasActiveContext: Bool {
        !contextSources.isEmpty
    }

    var compiledContext: CompiledContext? {
        CompiledContext.build(from: contextSources)
    }

    var totalContextEstimatedTokens: Int {
        compiledContext?.totalEstimatedTokens ?? contextSources.reduce(0) { $0 + $1.estimatedTokens }
    }

    var totalContextTokenLabel: String {
        let tokens = totalContextEstimatedTokens
        if tokens >= 1000 {
            return String(format: "~%.1fk tok", Double(tokens) / 1000.0)
        }
        return "~\(tokens) tok"
    }

    func effectiveModelPreset(
        defaults: UserDefaults = .standard,
        cliInstalled: (SubscriptionCLI) -> Bool = SubscriptionCLIService.isInstalled
    ) -> ModelPreset {
        guard hasActiveContext else { return selectedModelPreset }

        if let override = contextModelOverride,
           isPresetAvailable(override, defaults: defaults, cliInstalled: cliInstalled) {
            return override
        }

        guard autoUpgradeModelForContext else {
            return selectedModelPreset
        }

        let upgraded = selectedModelPreset.nuancedContextPreset
        if upgraded != selectedModelPreset,
           isPresetAvailable(upgraded, defaults: defaults, cliInstalled: cliInstalled) {
            return upgraded
        }

        return selectedModelPreset
    }

    func isPresetAvailable(
        _ preset: ModelPreset,
        defaults: UserDefaults = .standard,
        cliInstalled: (SubscriptionCLI) -> Bool = SubscriptionCLIService.isInstalled
    ) -> Bool {
        if preset.isLocalModelPreset {
            return !localModelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        if let cli = preset.subscriptionCLI {
            return cliInstalled(cli)
        }
        return APIKeyStore.hasKey(for: preset.provider, defaults: defaults)
    }

    var activeContextModelBadge: String? {
        guard hasActiveContext, !useMockMode else { return nil }
        let base = selectedModelPreset
        let effective = effectiveModelPreset()
        if effective.isLocalModelPreset {
            return LocalModelOption.shortDisplayName(for: localModelName)
        }
        if effective != base {
            return "↑ \(effective.shortLabel)"
        }
        if autoUpgradeModelForContext, let desc = base.contextUpgradeDescription {
            return "↑ \(desc)"
        }
        return effective.shortLabel
    }

    var composedPrompt: String {
        guard let compilationResult else { return "" }
        return PromptComposer.compose(
            result: compilationResult,
            selections: selectedOptions,
            filledInputs: filledInputs,
            customInputs: customInputs,
            lockedDecisions: lockedDecisions
        )
    }

    func refreshAccessibilityStatus() {
        accessibilityGranted = OverlayPanelController.isAccessibilityTrusted(prompt: false)
    }

    func prepareForShow() {
        compileTask?.cancel()
        compileTask = nil
        autoCompileDebounceTask?.cancel()
        autoCompileDebounceTask = nil
        stage = .input
        transcript = ""
        compilationResult = nil
        selectedOptions = [:]
        filledInputs = [:]
        customInputs = [:]
        customFocusTargetDecisionID = nil
        activeCustomFocusDecisionID = nil
        depthHistory = []
        lockedDecisions = []
        focusedDecisionIndex = 0
        errorMessage = nil
        statusToast = nil
        isRecompilingInPlace = false
        isStreamingDecisions = false
        isGoingDeeper = false
        isShowingAPIKeysSheet = false
        isShowingContextSheet = false
        isShowingHistorySheet = false
        activeHistoryEntryID = nil
        contextErrorMessage = nil
        isEditingExistingTranscript = false
        refreshAccessibilityStatus()
        focusRequestID = UUID()
    }

    // MARK: - Context Sources Management

    private static var contextStorageURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("DecisionCompiler", isDirectory: true)
            .appendingPathComponent("context_sources.json")
    }

    private static func loadPersistedContextSources() -> [ContextSource] {
        guard let data = try? Data(contentsOf: contextStorageURL),
              let decoded = try? JSONDecoder().decode([ContextSource].self, from: data) else {
            return []
        }
        return decoded
    }

    private func persistContextSources() {
        guard usePersistence else { return }
        let url = Self.contextStorageURL
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(contextSources) {
            try? data.write(to: url, options: .atomic)
        }
    }

    func upsertContextSource(_ source: ContextSource) {
        if let idx = contextSources.firstIndex(where: { $0.id == source.id }) {
            contextSources[idx] = source
        } else {
            contextSources.append(source)
        }
        persistContextSources()
        cubePulseCount += 1
    }

    func removeContextSource(id: String) {
        contextSources.removeAll { $0.id == id }
        persistContextSources()
        cubePulseCount += 1
    }

    func clearAllContextSources() {
        contextSources.removeAll()
        contextErrorMessage = nil
        persistContextSources()
        cubePulseCount += 1
    }

    func attachLocalURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        contextErrorMessage = nil
        isLoadingContext = true

        Task { [weak self] in
            var loaded: [ContextSource] = []
            var firstError: String?

            for url in urls {
                do {
                    let source = try await Task.detached(priority: .userInitiated) {
                        try ContextLoader.loadLocalURL(url)
                    }.value
                    loaded.append(source)
                } catch {
                    if firstError == nil {
                        firstError = error.localizedDescription
                    }
                }
            }

            guard let self else { return }
            self.isLoadingContext = false
            for source in loaded {
                self.upsertContextSource(source)
            }
            if let firstError {
                self.contextErrorMessage = firstError
                if loaded.isEmpty {
                    self.showToast(firstError)
                }
            } else if !loaded.isEmpty {
                let label = loaded.count == 1 ? loaded[0].title : "\(loaded.count) context sources"
                self.showToast("Attached \(label)")
            }
        }
    }

    func attachGitHubRepo(_ rawInput: String) {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            contextErrorMessage = ContextLoaderError.invalidGitHubReference.errorDescription
            return
        }

        contextErrorMessage = nil
        isLoadingContext = true

        Task { [weak self] in
            do {
                let source = try await Task.detached(priority: .userInitiated) {
                    try await ContextLoader.loadGitHub(trimmed)
                }.value
                guard let self else { return }
                self.isLoadingContext = false
                self.upsertContextSource(source)
                self.showToast("Attached \(source.title)")
            } catch {
                guard let self else { return }
                self.isLoadingContext = false
                self.contextErrorMessage = error.localizedDescription
            }
        }
    }

    func refreshContextSource(id: String) {
        guard let existing = contextSources.first(where: { $0.id == id }) else { return }
        contextErrorMessage = nil
        isLoadingContext = true

        Task { [weak self] in
            do {
                let refreshed = try await Task.detached(priority: .userInitiated) {
                    try await ContextLoader.refresh(existing)
                }.value
                guard let self else { return }
                self.isLoadingContext = false
                self.upsertContextSource(refreshed)
                self.showToast("Refreshed \(refreshed.title)")
            } catch {
                guard let self else { return }
                self.isLoadingContext = false
                self.contextErrorMessage = error.localizedDescription
            }
        }
    }

    func refreshModifiedLocalSourcesIfNeeded() async {
        let localSnapshot = contextSources.filter(\.isLocalSource)
        guard !localSnapshot.isEmpty else { return }

        var updatedSources: [ContextSource] = []
        for source in localSnapshot {
            let url = URL(fileURLWithPath: source.locator)
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            let currentModDate = attrs?[.modificationDate] as? Date
            if let currentModDate, let prevModDate = source.sourceModificationDate, currentModDate <= prevModDate {
                continue
            }
            if let reloaded = try? await Task.detached(priority: .userInitiated, operation: {
                try ContextLoader.loadLocalURL(url)
            }).value {
                updatedSources.append(reloaded)
            }
        }

        if !updatedSources.isEmpty {
            for item in updatedSources {
                upsertContextSource(item)
            }
        }
    }

    func handleTranscriptChange(from oldValue: String, to newValue: String) {
        guard stage == .input else { return }

        // Cancel any pending auto-compile whenever text is actively streaming or changing.
        autoCompileDebounceTask?.cancel()
        autoCompileDebounceTask = nil

        guard triggerMode == .auto,
              !isEditingExistingTranscript else { return }

        let oldTrimmed = oldValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let newTrimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)

        // Small incremental deltas (typing or live dictation streaming) shouldn't fire mid-sentence;
        // bulk paste or OpenWhispr cleanup replacement into the pill does after settling.
        let newWordCount = newTrimmed.split(whereSeparator: \.isWhitespace).count
        let isBulkPasteFromEmpty = oldTrimmed.isEmpty && newWordCount >= 2 && newTrimmed.count >= 8
        let isCleanupReplacement = !oldTrimmed.isEmpty
            && newTrimmed.count >= 10
            && (!newTrimmed.hasPrefix(oldTrimmed) || (newTrimmed.count - oldTrimmed.count >= 12))
        guard isBulkPasteFromEmpty || isCleanupReplacement else { return }

        if SensitiveTextFilter.isSensitiveOrNonPrompt(newTrimmed) {
            showToast("Skipped auto-analyze (looks like a key/link)")
            return
        }

        autoCompileDebounceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled,
                  let self,
                  self.stage == .input,
                  self.triggerMode == .auto else { return }
            let latest = self.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !latest.isEmpty, !SensitiveTextFilter.isSensitiveOrNonPrompt(latest) else { return }
            self.compile()
        }
    }

    func stopCompiling(showStoppedToast: Bool = true) {
        let wasCompiling = isCompiling || autoCompileDebounceTask != nil
        compileTask?.cancel()
        compileTask = nil
        autoCompileDebounceTask?.cancel()
        autoCompileDebounceTask = nil
        isRecompilingInPlace = false
        isStreamingDecisions = false
        isGoingDeeper = false

        if stage == .compiling {
            stage = (compilationResult != nil) ? .brief : .input
        }

        if showStoppedToast && wasCompiling {
            showToast("Stopped")
        }
    }

    func runExample(_ text: String) {
        isEditingExistingTranscript = false
        transcript = text
        compile()
    }

    func ingestClipboard(_ text: String, autoCompile: Bool, checkSensitive: Bool = true) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if autoCompile && checkSensitive && SensitiveTextFilter.isSensitiveOrNonPrompt(trimmed) {
            showToast("Ignored clipboard secret/link in Auto mode")
            return
        }

        autoCompileDebounceTask?.cancel()
        autoCompileDebounceTask = nil
        isEditingExistingTranscript = false
        transcript = trimmed
        cubePulseCount += 1
        if autoCompile {
            compile()
        }
    }

    func toggleTriggerMode() {
        triggerMode = (triggerMode == .manual) ? .auto : .manual
        cubePulseCount += 1
    }

    func selectModelPreset(
        _ preset: ModelPreset,
        defaults: UserDefaults = .standard,
        cliInstalled: (SubscriptionCLI) -> Bool = SubscriptionCLIService.isInstalled
    ) {
        if preset.isLocalModelPreset {
            errorMessage = nil
            let cleanName = localModelName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanName.isEmpty {
                selectedModelPreset = .localModel
                useMockMode = false
                isShowingAPIKeysSheet = false
                showToast("Using Local \(LocalModelOption.shortDisplayName(for: cleanName))")
            } else {
                isShowingAPIKeysSheet = true
                showToast("Enter or detect a local Gemma / Ollama model first")
            }
            return
        }

        if let cli = preset.subscriptionCLI {
            errorMessage = nil
            if cliInstalled(cli) {
                selectedModelPreset = preset
                useMockMode = false
                isShowingAPIKeysSheet = false
                showToast("Using \(preset.shortLabel)")
            } else {
                showToast("Install '\(cli.cliName)' CLI and sign in first")
            }
            return
        }

        selectedModelPreset = preset
        errorMessage = nil
        if APIKeyStore.hasKey(for: preset.provider, defaults: defaults) {
            useMockMode = false
        } else {
            isShowingAPIKeysSheet = true
            showToast("Add \(preset.provider.displayName) API key to enable \(preset.shortLabel)")
        }
    }

    func selectLocalModel(_ option: LocalModelOption) {
        localModelRuntime = option.runtime
        localModelBaseURL = option.baseURL
        localModelName = option.modelName
        selectedModelPreset = .localModel
        useMockMode = false
        errorMessage = nil
        isShowingAPIKeysSheet = false
        cubePulseCount += 1
        showToast("Using Local \(option.shortLabel)")
    }

    func saveLocalModelConfig(
        runtime: LocalRuntimeKind,
        baseURL: String,
        modelName: String,
        activate: Bool = true
    ) {
        let trimmedName = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        localModelRuntime = runtime
        localModelBaseURL = trimmedURL.isEmpty ? runtime.defaultBaseURL : trimmedURL
        localModelName = trimmedName

        if activate && !trimmedName.isEmpty {
            selectedModelPreset = .localModel
            useMockMode = false
            errorMessage = nil
            isShowingAPIKeysSheet = false
            cubePulseCount += 1
            showToast("Using Local \(LocalModelOption.shortDisplayName(for: trimmedName))")
        }
    }

    func refreshLocalModels() {
        guard !isDiscoveringLocalModels else { return }
        isDiscoveringLocalModels = true
        let ollamaURL = (localModelRuntime == .ollama) ? localModelBaseURL : LocalRuntimeKind.ollama.defaultBaseURL
        let compatURL = (localModelRuntime == .openAICompatible) ? localModelBaseURL : LocalRuntimeKind.openAICompatible.defaultBaseURL

        Task { [weak self] in
            let models = await LocalModelService.discoverModels(
                ollamaURL: ollamaURL,
                openAICompatibleURL: compatURL
            )
            guard let self else { return }
            self.isDiscoveringLocalModels = false
            self.discoveredLocalModels = models
        }
    }

    func saveAPIKeys(
        gemini: String?,
        openai: String?,
        claude: String?,
        preferredProvider: LLMProvider? = nil,
        defaults: UserDefaults = .standard
    ) {
        if let gemini { APIKeyStore.setSavedKey(gemini, for: .gemini, defaults: defaults) }
        if let openai { APIKeyStore.setSavedKey(openai, for: .openai, defaults: defaults) }
        if let claude { APIKeyStore.setSavedKey(claude, for: .claude, defaults: defaults) }
        apiKeyVersion += 1

        if let preferred = preferredProvider, APIKeyStore.hasKey(for: preferred, defaults: defaults) {
            if selectedModelPreset.isSubscriptionPreset || selectedModelPreset.provider != preferred {
                selectedModelPreset = preferred.recommendedPreset
            }
            useMockMode = false
            errorMessage = nil
            isShowingAPIKeysSheet = false
            showToast("Using \(selectedModelPreset.shortLabel)")
            return
        }

        if selectedModelPreset.isSubscriptionPreset,
           let cli = selectedModelPreset.subscriptionCLI,
           SubscriptionCLIService.isInstalled(cli) {
            useMockMode = false
            errorMessage = nil
            isShowingAPIKeysSheet = false
            showToast("Using \(selectedModelPreset.shortLabel)")
            return
        }

        if APIKeyStore.hasKey(for: selectedModelPreset.provider, defaults: defaults) {
            useMockMode = false
            errorMessage = nil
            isShowingAPIKeysSheet = false
            showToast("Saved · Using \(selectedModelPreset.shortLabel)")
        } else if APIKeyStore.hasAnyConfiguredKey(defaults: defaults) {
            let recommended = APIKeyStore.defaultPresetForAvailableKeys(defaults: defaults)
            selectedModelPreset = recommended
            useMockMode = false
            errorMessage = nil
            isShowingAPIKeysSheet = false
            showToast("Switched to \(recommended.shortLabel)")
        } else {
            useMockMode = true
            isShowingAPIKeysSheet = false
            showToast("Switched to Mock (no API keys saved)")
        }
    }

    func compile(forceMock: Bool = false) {
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "Dictate or type a short idea first."
            return
        }

        autoCompileDebounceTask?.cancel()
        autoCompileDebounceTask = nil
        isEditingExistingTranscript = false
        compileTask?.cancel()
        activeHistoryEntryID = nil
        depthHistory = []
        lockedDecisions = []
        isGoingDeeper = false
        isStreamingDecisions = false
        errorMessage = nil
        statusToast = nil
        stage = .compiling

        let shouldUseMock = useMockMode || forceMock
        compileTask = Task { [weak self] in
            guard let self else { return }

            await self.refreshModifiedLocalSourcesIfNeeded()
            guard !Task.isCancelled else { return }
            let contextSnapshot = self.compiledContext

            if shouldUseMock {
                let result = await MockDecisionProvider.compile(transcript: trimmed, context: contextSnapshot)
                guard !Task.isCancelled else { return }
                self.applyCompiledResult(result)
                return
            }

            do {
                let preset = self.effectiveModelPreset()
                let apiKey = APIKeyStore.resolvedKey(for: preset.provider)
                let result = try await LLMServiceRouter.compileStreaming(
                    preset: preset,
                    transcript: trimmed,
                    context: contextSnapshot,
                    localConfig: self.localModelConfig,
                    apiKey: apiKey
                ) { partial in
                    await MainActor.run { [weak self] in
                        guard let self else { return }
                        let isFirst = !self.isStreamingDecisions
                        self.applyStreamingPartialResult(partial, isFirstChunk: isFirst)
                    }
                }
                guard !Task.isCancelled else { return }
                self.finishStreamingResult(result)
            } catch {
                guard !Task.isCancelled else { return }
                self.isStreamingDecisions = false
                if self.compilationResult?.decisions.isEmpty ?? true {
                    self.stage = .input
                    self.onStageLayoutChange?(.input)
                    self.focusRequestID = UUID()
                }
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func applyStreamingPartialResult(_ rawResult: CompilationResult, isFirstChunk: Bool) {
        let result = rawResult.sanitized(fallbackTranscript: transcript)
        guard !result.resolvedMissingInputs.isEmpty || !result.decisions.isEmpty else {
            return
        }

        isRecompilingInPlace = false
        isStreamingDecisions = true

        if isFirstChunk || compilationResult == nil {
            compilationResult = result
            selectedOptions = PromptComposer.defaultSelections(for: result)
            let allowedIDs = Set(result.resolvedMissingInputs.map(\.id))
            filledInputs = filledInputs.filter { allowedIDs.contains($0.key) }
            let allowedDecisionIDs = Set(result.decisions.map(\.id))
            customInputs = customInputs.filter { allowedDecisionIDs.contains($0.key) }
            customFocusTargetDecisionID = nil
            activeCustomFocusDecisionID = nil
            focusedDecisionIndex = 0
            stage = .brief
            revealID = UUID()
            onStageLayoutChange?(.brief)
            if !result.resolvedMissingInputs.isEmpty {
                missingInputFocusID = UUID()
            }
        } else {
            compilationResult = result
            for decision in result.decisions where selectedOptions[decision.id] == nil {
                selectedOptions[decision.id] = decision.defaultOptionId
            }
        }
        cubePulseCount += 1
    }

    func finishStreamingResult(_ rawResult: CompilationResult) {
        let result = rawResult.sanitized(fallbackTranscript: transcript)
        guard !result.decisions.isEmpty else {
            isStreamingDecisions = false
            isRecompilingInPlace = false
            isGoingDeeper = false
            stage = .input
            errorMessage = "No decisions could be extracted. Try adding a few more words."
            focusRequestID = UUID()
            return
        }

        if isStreamingDecisions, compilationResult != nil {
            let previousHadMissing = !(compilationResult?.resolvedMissingInputs.isEmpty ?? true)
            compilationResult = result
            let allowedIDs = Set(result.resolvedMissingInputs.map(\.id))
            filledInputs = filledInputs.filter { allowedIDs.contains($0.key) }
            let allowedDecisionIDs = Set(result.decisions.map(\.id))
            customInputs = customInputs.filter { allowedDecisionIDs.contains($0.key) }
            for decision in result.decisions where selectedOptions[decision.id] == nil {
                selectedOptions[decision.id] = decision.defaultOptionId
            }
            if !previousHadMissing && !result.resolvedMissingInputs.isEmpty {
                missingInputFocusID = UUID()
            }
            stage = .brief
            isStreamingDecisions = false
            isRecompilingInPlace = false
            isGoingDeeper = false
            cubePulseCount += 1
            saveCurrentBriefToHistory()
        } else {
            isStreamingDecisions = false
            isRecompilingInPlace = false
            isGoingDeeper = false
            applyCompiledResult(result)
        }
    }

    func applyCompiledResult(_ rawResult: CompilationResult) {
        let result = rawResult.sanitized(fallbackTranscript: transcript)
        guard !result.decisions.isEmpty else {
            isStreamingDecisions = false
            isRecompilingInPlace = false
            isGoingDeeper = false
            stage = .input
            errorMessage = "No decisions could be extracted. Try adding a few more words."
            focusRequestID = UUID()
            return
        }

        isStreamingDecisions = false
        compilationResult = result
        selectedOptions = PromptComposer.defaultSelections(for: result)
        let allowedIDs = Set(result.resolvedMissingInputs.map(\.id))
        filledInputs = filledInputs.filter { allowedIDs.contains($0.key) }
        let allowedDecisionIDs = Set(result.decisions.map(\.id))
        customInputs = customInputs.filter { allowedDecisionIDs.contains($0.key) }
        customFocusTargetDecisionID = nil
        activeCustomFocusDecisionID = nil
        focusedDecisionIndex = 0
        stage = .brief
        revealID = UUID()
        onStageLayoutChange?(.brief)
        if !result.resolvedMissingInputs.isEmpty {
            missingInputFocusID = UUID()
        }
        saveCurrentBriefToHistory()
    }

    func selectOption(_ optionId: String, for decisionId: String) {
        if optionId == DecisionOption.customOptionID {
            selectCustomOption(for: decisionId, focusField: true)
            return
        }
        selectedOptions[decisionId] = optionId
        cubePulseCount += 1
        if let decisions = compilationResult?.decisions,
           let idx = decisions.firstIndex(where: { $0.id == decisionId }) {
            focusedDecisionIndex = idx
        }
    }

    func selectCustomOption(for decisionId: String, focusField: Bool = true) {
        selectedOptions[decisionId] = DecisionOption.customOptionID
        cubePulseCount += 1
        if let decisions = compilationResult?.decisions,
           let idx = decisions.firstIndex(where: { $0.id == decisionId }) {
            focusedDecisionIndex = idx
        }
        if focusField {
            customFocusTargetDecisionID = decisionId
            customFocusRequestID = UUID()
        }
    }

    func requestCustomFocusForFocusedDecisionIfNeeded() -> Bool {
        guard let decisions = compilationResult?.decisions,
              decisions.indices.contains(focusedDecisionIndex) else { return false }
        let decision = decisions[focusedDecisionIndex]
        guard selectedOptions[decision.id] == DecisionOption.customOptionID else { return false }
        let customText = (customInputs[decision.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard customText.isEmpty else { return false }
        customFocusTargetDecisionID = decision.id
        customFocusRequestID = UUID()
        return true
    }

    func moveFocusedDecision(by delta: Int) {
        guard let decisions = compilationResult?.decisions, !decisions.isEmpty else { return }
        let count = decisions.count
        focusedDecisionIndex = (focusedDecisionIndex + delta % count + count) % count
    }

    func cycleOptionForFocusedDecision(by delta: Int) {
        guard let decisions = compilationResult?.decisions,
              decisions.indices.contains(focusedDecisionIndex) else { return }
        let decision = decisions[focusedDecisionIndex]
        let allOptionIDs = decision.options.map(\.id) + [DecisionOption.customOptionID]
        guard !allOptionIDs.isEmpty else { return }

        let currentId = selectedOptions[decision.id] ?? decision.defaultOptionId
        let currentIndex = allOptionIDs.firstIndex(of: currentId) ?? 0
        let count = allOptionIDs.count
        let nextIndex = (currentIndex + delta % count + count) % count
        selectedOptions[decision.id] = allOptionIDs[nextIndex]
        cubePulseCount += 1
    }

    func selectOptionIndex(_ index: Int) {
        guard let decisions = compilationResult?.decisions,
              decisions.indices.contains(focusedDecisionIndex) else { return }
        let decision = decisions[focusedDecisionIndex]
        if index == decision.options.count {
            selectCustomOption(for: decision.id, focusField: true)
            return
        }
        guard decision.options.indices.contains(index) else { return }
        selectedOptions[decision.id] = decision.options[index].id
        cubePulseCount += 1
    }

    func goDeeper(forceMock: Bool = false) {
        guard stage == .brief,
              let currentResult = compilationResult,
              !isCompiling else { return }

        let snapshot = DepthSnapshot(
            result: currentResult,
            selectedOptions: selectedOptions,
            filledInputs: filledInputs,
            customInputs: customInputs,
            lockedDecisions: lockedDecisions
        )
        let newlyLocked = PromptComposer.resolvedDecisions(
            result: currentResult,
            selections: selectedOptions,
            filledInputs: filledInputs,
            customInputs: customInputs,
            depth: currentDepth
        )
        let nextLocked = lockedDecisions + newlyLocked
        let alreadyDecided = nextLocked.map(\.category)
        let nextDepth = currentDepth + 1
        let currentPromptSnapshot = composedPrompt
        let baseTranscript = currentResult.rawTranscript

        compileTask?.cancel()
        errorMessage = nil
        statusToast = nil
        isRecompilingInPlace = true
        isStreamingDecisions = false
        isGoingDeeper = true
        cubePulseCount += 1

        let shouldUseMock = useMockMode || forceMock
        compileTask = Task { [weak self] in
            guard let self else { return }

            let contextSnapshot = self.compiledContext

            if shouldUseMock {
                let result = await MockDecisionProvider.compileDeeper(
                    rawTranscript: baseTranscript,
                    currentPrompt: currentPromptSnapshot,
                    depth: nextDepth,
                    context: contextSnapshot
                )
                guard !Task.isCancelled else { return }
                self.depthHistory.append(snapshot)
                self.lockedDecisions = nextLocked
                self.filledInputs = [:]
                self.customInputs = [:]
                self.isRecompilingInPlace = false
                self.isGoingDeeper = false
                self.applyCompiledResult(result)
                self.cubePulseCount += 1
                return
            }

            do {
                let preset = self.effectiveModelPreset()
                let apiKey = APIKeyStore.resolvedKey(for: preset.provider)
                let result = try await LLMServiceRouter.compileDeeperStreaming(
                    preset: preset,
                    rawTranscript: baseTranscript,
                    currentPrompt: currentPromptSnapshot,
                    alreadyDecidedCategories: alreadyDecided,
                    depth: nextDepth,
                    context: contextSnapshot,
                    localConfig: self.localModelConfig,
                    apiKey: apiKey
                ) { partial in
                    await MainActor.run { [weak self] in
                        guard let self else { return }
                        let isFirst = !self.isStreamingDecisions
                        if isFirst {
                            self.depthHistory.append(snapshot)
                            self.lockedDecisions = nextLocked
                            self.filledInputs = [:]
                            self.customInputs = [:]
                        }
                        self.applyStreamingPartialResult(partial, isFirstChunk: isFirst)
                    }
                }
                guard !Task.isCancelled else { return }
                if !self.isStreamingDecisions {
                    self.depthHistory.append(snapshot)
                    self.lockedDecisions = nextLocked
                    self.filledInputs = [:]
                    self.customInputs = [:]
                }
                self.finishStreamingResult(result)
            } catch {
                guard !Task.isCancelled else { return }
                self.isStreamingDecisions = false
                self.isRecompilingInPlace = false
                self.isGoingDeeper = false
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func stepBackDepth() {
        guard !isCompiling, let previous = depthHistory.popLast() else { return }
        compilationResult = previous.result
        selectedOptions = previous.selectedOptions
        filledInputs = previous.filledInputs
        customInputs = previous.customInputs
        customFocusTargetDecisionID = nil
        activeCustomFocusDecisionID = nil
        lockedDecisions = previous.lockedDecisions
        focusedDecisionIndex = 0
        errorMessage = nil
        stage = .brief
        revealID = UUID()
        cubePulseCount += 1
    }

    func recompile(forceMock: Bool = false) {
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, stage == .brief else { return }

        // If already at Depth 2+, Redo regenerates the current depth layer on top of the locked prior depth.
        if let parent = depthHistory.last {
            let parentPrompt = PromptComposer.compose(
                result: parent.result,
                selections: parent.selectedOptions,
                filledInputs: parent.filledInputs,
                customInputs: parent.customInputs,
                lockedDecisions: parent.lockedDecisions
            )
            let alreadyDecided = lockedDecisions.map(\.category)
            let targetDepth = currentDepth
            let baseTranscript = parent.result.rawTranscript

            compileTask?.cancel()
            errorMessage = nil
            statusToast = nil
            isRecompilingInPlace = true
            isStreamingDecisions = false
            isGoingDeeper = true
            cubePulseCount += 1

            let shouldUseMock = useMockMode || forceMock
            compileTask = Task { [weak self] in
                guard let self else { return }

                let contextSnapshot = self.compiledContext

                if shouldUseMock {
                    let result = await MockDecisionProvider.compileDeeper(
                        rawTranscript: baseTranscript,
                        currentPrompt: parentPrompt,
                        depth: targetDepth,
                        context: contextSnapshot
                    )
                    guard !Task.isCancelled else { return }
                    self.isRecompilingInPlace = false
                    self.isGoingDeeper = false
                    self.applyCompiledResult(result)
                    self.cubePulseCount += 1
                    return
                }

                do {
                    let preset = self.effectiveModelPreset()
                    let apiKey = APIKeyStore.resolvedKey(for: preset.provider)
                    let result = try await LLMServiceRouter.compileDeeperStreaming(
                        preset: preset,
                        rawTranscript: baseTranscript,
                        currentPrompt: parentPrompt,
                        alreadyDecidedCategories: alreadyDecided,
                        depth: targetDepth,
                        context: contextSnapshot,
                        localConfig: self.localModelConfig,
                        apiKey: apiKey
                    ) { partial in
                        await MainActor.run { [weak self] in
                            guard let self else { return }
                            let isFirst = !self.isStreamingDecisions
                            self.applyStreamingPartialResult(partial, isFirstChunk: isFirst)
                        }
                    }
                    guard !Task.isCancelled else { return }
                    self.finishStreamingResult(result)
                } catch {
                    guard !Task.isCancelled else { return }
                    self.isStreamingDecisions = false
                    self.isRecompilingInPlace = false
                    self.isGoingDeeper = false
                    self.errorMessage = error.localizedDescription
                }
            }
            return
        }

        compileTask?.cancel()
        errorMessage = nil
        statusToast = nil
        isRecompilingInPlace = true
        isStreamingDecisions = false
        isGoingDeeper = false
        cubePulseCount += 1

        let shouldUseMock = useMockMode || forceMock
        compileTask = Task { [weak self] in
            guard let self else { return }

            await self.refreshModifiedLocalSourcesIfNeeded()
            guard !Task.isCancelled else { return }
            let contextSnapshot = self.compiledContext

            if shouldUseMock {
                let result = await MockDecisionProvider.compile(transcript: trimmed, context: contextSnapshot)
                guard !Task.isCancelled else { return }
                self.isRecompilingInPlace = false
                self.applyCompiledResult(result)
                self.cubePulseCount += 1
                return
            }

            do {
                let preset = self.effectiveModelPreset()
                let apiKey = APIKeyStore.resolvedKey(for: preset.provider)
                let result = try await LLMServiceRouter.compileStreaming(
                    preset: preset,
                    transcript: trimmed,
                    context: contextSnapshot,
                    localConfig: self.localModelConfig,
                    apiKey: apiKey
                ) { partial in
                    await MainActor.run { [weak self] in
                        guard let self else { return }
                        let isFirst = !self.isStreamingDecisions
                        self.applyStreamingPartialResult(partial, isFirstChunk: isFirst)
                    }
                }
                guard !Task.isCancelled else { return }
                self.finishStreamingResult(result)
            } catch {
                guard !Task.isCancelled else { return }
                self.isStreamingDecisions = false
                self.isRecompilingInPlace = false
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func returnToInput() {
        compileTask?.cancel()
        compileTask = nil
        autoCompileDebounceTask?.cancel()
        autoCompileDebounceTask = nil
        isRecompilingInPlace = false
        isStreamingDecisions = false
        isGoingDeeper = false
        isEditingExistingTranscript = true
        stage = .input
        errorMessage = nil
        onStageLayoutChange?(.input)
        focusRequestID = UUID()
    }

    func saveCurrentBriefToHistory() {
        guard compilationResult != nil else { return }
        let prompt = composedPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }

        let raw = (compilationResult?.rawTranscript ?? transcript).trimmingCharacters(in: .whitespacesAndNewlines)
        let entryID = activeHistoryEntryID ?? UUID()
        activeHistoryEntryID = entryID

        let entry = PromptHistoryEntry(
            id: entryID,
            createdAt: Date(),
            rawTranscript: raw.isEmpty ? transcript : raw,
            enrichedPrompt: composedPrompt,
            depth: currentDepth,
            modelLabel: activeCompilerLabel,
            contextTitles: contextSources.map(\.title),
            compilationResult: compilationResult,
            selectedOptions: selectedOptions,
            filledInputs: filledInputs,
            customInputs: customInputs,
            lockedDecisions: lockedDecisions
        )

        PromptHistoryStore.upsert(entry, into: &promptHistory)
        if usePersistence {
            PromptHistoryStore.save(promptHistory)
        }
    }

    func toggleHistorySheet() {
        if isShowingHistorySheet {
            isShowingHistorySheet = false
            return
        }
        saveCurrentBriefToHistory()
        isShowingAPIKeysSheet = false
        isShowingContextSheet = false
        isShowingHistorySheet = true
    }

    func copyHistoryEntry(_ entry: PromptHistoryEntry) {
        if let onWriteClipboard {
            onWriteClipboard(entry.enrichedPrompt)
        } else {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(entry.enrichedPrompt, forType: .string)
        }
        showToast("Copied past prompt")
    }

    func restoreHistoryEntry(_ entry: PromptHistoryEntry) {
        compileTask?.cancel()
        compileTask = nil
        autoCompileDebounceTask?.cancel()
        autoCompileDebounceTask = nil
        isRecompilingInPlace = false
        isStreamingDecisions = false
        isGoingDeeper = false
        isEditingExistingTranscript = false
        isShowingHistorySheet = false
        isShowingContextSheet = false
        isShowingAPIKeysSheet = false

        activeHistoryEntryID = entry.id
        transcript = entry.rawTranscript
        depthHistory = []
        errorMessage = nil
        statusToast = nil

        if let result = entry.compilationResult {
            compilationResult = result
            selectedOptions = entry.selectedOptions.isEmpty
                ? PromptComposer.defaultSelections(for: result)
                : entry.selectedOptions
            filledInputs = entry.filledInputs
            customInputs = entry.customInputs
            lockedDecisions = entry.lockedDecisions
            focusedDecisionIndex = 0
            customFocusTargetDecisionID = nil
            activeCustomFocusDecisionID = nil
            stage = .brief
            revealID = UUID()
            onStageLayoutChange?(.brief)
            cubePulseCount += 1
        } else {
            compilationResult = nil
            selectedOptions = [:]
            filledInputs = [:]
            customInputs = [:]
            lockedDecisions = []
            stage = .input
            onStageLayoutChange?(.input)
            focusRequestID = UUID()
        }
    }

    func deleteHistoryEntry(id: UUID) {
        promptHistory.removeAll { $0.id == id }
        if activeHistoryEntryID == id {
            activeHistoryEntryID = nil
        }
        if usePersistence {
            PromptHistoryStore.save(promptHistory)
        }
    }

    func clearPromptHistory() {
        promptHistory.removeAll()
        activeHistoryEntryID = nil
        if usePersistence {
            PromptHistoryStore.save(promptHistory)
        }
    }

    func copyPromptOnly() {
        let prompt = composedPrompt
        guard !prompt.isEmpty else { return }
        saveCurrentBriefToHistory()
        if let onWriteClipboard {
            onWriteClipboard(prompt)
        } else {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(prompt, forType: .string)
        }
        showToast("Copied to clipboard")
    }

    func pasteAndDismiss() {
        let prompt = composedPrompt
        guard !prompt.isEmpty else { return }
        saveCurrentBriefToHistory()
        compileTask?.cancel()
        compileTask = nil
        autoCompileDebounceTask?.cancel()
        autoCompileDebounceTask = nil
        isRecompilingInPlace = false
        isStreamingDecisions = false
        isGoingDeeper = false
        onPasteAndDismiss?(prompt)
    }

    func cancelAndDismiss() {
        compileTask?.cancel()
        compileTask = nil
        autoCompileDebounceTask?.cancel()
        autoCompileDebounceTask = nil
        isRecompilingInPlace = false
        isStreamingDecisions = false
        isGoingDeeper = false
        onCancelAndDismiss?()
    }

    func toggleMockMode() {
        useMockMode.toggle()
        errorMessage = nil
    }

    func showToast(_ message: String) {
        toastTask?.cancel()
        statusToast = message
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            self?.statusToast = nil
        }
    }
}
