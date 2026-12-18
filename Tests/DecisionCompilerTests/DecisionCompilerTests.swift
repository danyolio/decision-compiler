import SQLite3
import XCTest
@testable import DecisionCompiler

final class DecisionCompilerTests: XCTestCase {
    func testCompilationResultDecodesExpectedGeminiSchema() throws {
        let json = """
        {
          "rawTranscript": "make a promo post for our Friday workshop",
          "inferredGoal": "Create a promotional social graphic for Friday's workshop",
          "decisions": [
            {
              "id": "format",
              "category": "Format",
              "question": "Where is this going?",
              "defaultOptionId": "ig_story",
              "options": [
                {
                  "id": "ig_story",
                  "label": "IG Story (9:16)",
                  "promptFragment": "formatted as a vertical 9:16 Instagram Story"
                },
                {
                  "id": "square_post",
                  "label": "Square Post (1:1)",
                  "promptFragment": "formatted as a 1:1 square feed post"
                }
              ]
            }
          ]
        }
        """

        let data = try XCTUnwrap(json.data(using: .utf8))
        let decoded = try JSONDecoder().decode(CompilationResult.self, from: data)

        XCTAssertEqual(decoded.rawTranscript, "make a promo post for our Friday workshop")
        XCTAssertEqual(decoded.decisions.count, 1)
        XCTAssertEqual(decoded.decisions[0].defaultOptionId, "ig_story")
        XCTAssertEqual(decoded.decisions[0].options.count, 2)
    }

    func testSanitizedRecoversInvalidDefaultAndEmptyTranscript() {
        let result = CompilationResult(
            rawTranscript: "   ",
            inferredGoal: "Draft a crisp release note",
            decisions: [
                DecisionNudge(
                    id: "tone ",
                    category: " Tone ",
                    question: "What tone? ",
                    options: [
                        DecisionOption(id: "crisp", label: "Crisp ", promptFragment: "using a crisp tone ")
                    ],
                    defaultOptionId: "missing_id"
                ),
                DecisionNudge(
                    id: "empty_row",
                    category: "Empty",
                    question: "Should be dropped",
                    options: [],
                    defaultOptionId: "none"
                )
            ]
        )

        let sanitized = result.sanitized(fallbackTranscript: "release notes for v2")
        XCTAssertEqual(sanitized.rawTranscript, "release notes for v2")
        XCTAssertEqual(sanitized.decisions.count, 1)
        XCTAssertEqual(sanitized.decisions[0].defaultOptionId, "crisp")
        XCTAssertEqual(sanitized.decisions[0].category, "Tone")
        XCTAssertEqual(sanitized.decisions[0].options[0].label, "Crisp")
    }

    func testPromptComposerUpdatesImmediatelyWhenFlippingChips() {
        let result = MockDecisionProvider.compileSync(transcript: "make a Canva flyer for summer launch")
        var selections = PromptComposer.defaultSelections(for: result)

        let initialPrompt = PromptComposer.compose(result: result, selections: selections)
        XCTAssertTrue(initialPrompt.contains("9:16 Instagram Story"))

        selections["format"] = "slide_16_9"
        let updatedPrompt = PromptComposer.compose(result: result, selections: selections)
        XCTAssertNotEqual(initialPrompt, updatedPrompt)
        XCTAssertTrue(updatedPrompt.contains("16:9 presentation"))
    }

    func testMockDecisionProviderAdaptsAcrossDomains() {
        let design = MockDecisionProvider.compileSync(transcript: "create an instagram story promo")
        XCTAssertEqual(design.decisions.map(\.category), ["Format", "Vibe", "Focal Point", "Must-haves"])

        let coding = MockDecisionProvider.compileSync(transcript: "fix the auth bug in my Swift API endpoint")
        XCTAssertEqual(coding.decisions.map(\.category), ["Scope", "Approach", "Verification", "Explanation"])

        let email = MockDecisionProvider.compileSync(transcript: "write a follow up email to the client")
        XCTAssertEqual(email.decisions.map(\.category), ["Tone", "Length", "Next Step", "Framing"])

        let general = MockDecisionProvider.compileSync(transcript: "plan our Q3 offsite agenda")
        XCTAssertEqual(general.decisions.map(\.category), ["Format", "Depth", "Audience", "Tone"])

        for sample in [design, coding, email, general] {
            XCTAssertTrue((3...4).contains(sample.decisions.count))
            for decision in sample.decisions {
                XCTAssertTrue((2...4).contains(decision.options.count))
                XCTAssertTrue(decision.options.contains(where: { $0.id == decision.defaultOptionId }))
            }
        }
    }

    func testGeminiRequestBodyUsesStructuredJSONSchemaAndFlashLiteDefault() throws {
        XCTAssertEqual(Config.geminiModel, "gemini-3.5-flash-lite")
        XCTAssertNil(Config.geminiThinkingLevel)

        // Default Flash-Lite omits thinkingConfig for fastest near-real-time JSON
        let fastBody = GeminiService.buildRequestBody(transcript: "make me an image")
        let fastEncoded = try JSONEncoder().encode(fastBody)
        let fastJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: fastEncoded) as? [String: Any])
        let fastConfig = try XCTUnwrap(fastJSON["generationConfig"] as? [String: Any])

        XCTAssertEqual(fastConfig["responseMimeType"] as? String, "application/json")
        XCTAssertNotNil(fastConfig["responseSchema"])
        XCTAssertNil(fastConfig["thinkingConfig"])

        // Presets with thinkingLevel (e.g., 3.8 Flash / 4 Neon) include thinkingConfig
        let lowBody = GeminiService.buildRequestBody(transcript: "refactor network client", thinkingLevel: "LOW")
        let lowEncoded = try JSONEncoder().encode(lowBody)
        let lowJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: lowEncoded) as? [String: Any])
        let lowConfig = try XCTUnwrap(lowJSON["generationConfig"] as? [String: Any])
        let thinkingConfig = try XCTUnwrap(lowConfig["thinkingConfig"] as? [String: Any])
        XCTAssertEqual(thinkingConfig["thinkingLevel"] as? String, "LOW")
    }

    func testPromptComposerWeavesMissingInputValuesLive() {
        let result = MockDecisionProvider.compileSync(transcript: "make me an image")
        XCTAssertEqual(result.resolvedMissingInputs.count, 1)

        let selections = PromptComposer.defaultSelections(for: result)
        let beforeTyping = PromptComposer.compose(result: result, selections: selections, filledInputs: [:])
        XCTAssertTrue(beforeTyping.contains("- Subject: [What should the image be of?]"))

        let afterTyping = PromptComposer.compose(
            result: result,
            selections: selections,
            filledInputs: ["image_subject": "a golden retriever surfing at sunset"]
        )
        XCTAssertTrue(afterTyping.contains("- Subject: Depicting a golden retriever surfing at sunset."))
    }

    func testCompilationResultDecodesMissingInputsAndBackwardCompatibleWithoutIt() throws {
        let withMissingJSON = """
        {
          "rawTranscript": "make me an image",
          "inferredGoal": "Generate a custom image",
          "missingInputs": [
            {
              "id": "image_subject",
              "label": "Subject",
              "question": "What should the image be of?",
              "placeholder": "e.g., A cozy neon cafe",
              "promptPrefix": "depicting"
            }
          ],
          "decisions": []
        }
        """
        let decodedWith = try JSONDecoder().decode(CompilationResult.self, from: XCTUnwrap(withMissingJSON.data(using: .utf8)))
        XCTAssertEqual(decodedWith.resolvedMissingInputs.count, 1)
        XCTAssertEqual(decodedWith.resolvedMissingInputs[0].id, "image_subject")

        let withoutMissingJSON = """
        {
          "rawTranscript": "hi",
          "inferredGoal": "Say hi",
          "decisions": []
        }
        """
        let decodedWithout = try JSONDecoder().decode(CompilationResult.self, from: XCTUnwrap(withoutMissingJSON.data(using: .utf8)))
        XCTAssertTrue(decodedWithout.resolvedMissingInputs.isEmpty)
    }

    func testGeminiDecodeResponseDataStripsCodeFencesAndSkipsThoughtParts() throws {
        let envelopeJSON = """
        {
          "candidates": [
            {
              "content": {
                "parts": [
                  {
                    "thought": true,
                    "text": "internal reasoning..."
                  },
                  {
                    "text": "```json\\n{\\"rawTranscript\\":\\"hi\\",\\"inferredGoal\\":\\"Say hi professionally\\",\\"decisions\\":[{\\"id\\":\\"tone\\",\\"category\\":\\"Tone\\",\\"question\\":\\"How formal?\\",\\"defaultOptionId\\":\\"warm\\",\\"options\\":[{\\"id\\":\\"warm\\",\\"label\\":\\"Warm & Direct\\",\\"promptFragment\\":\\"with a warm, direct greeting\\"}]}]}\\n```"
                  }
                ]
              }
            }
          ]
        }
        """

        let data = try XCTUnwrap(envelopeJSON.data(using: .utf8))
        let result = try GeminiService.decodeResponseData(data, fallbackTranscript: "hi")

        XCTAssertEqual(result.inferredGoal, "Say hi professionally")
        XCTAssertEqual(result.decisions.first?.options.first?.id, "warm")
    }

    @MainActor
    func testAppStateIncrementsCubePulseCountOnChipChanges() {
        let state = AppState(usePersistence: false)
        state.transcript = "make a Canva flyer"
        let mock = MockDecisionProvider.compileSync(transcript: state.transcript)
        state.applyCompiledResult(mock)

        let initialPulses = state.cubePulseCount
        state.cycleOptionForFocusedDecision(by: 1)
        XCTAssertEqual(state.cubePulseCount, initialPulses + 1)

        state.selectOptionIndex(0)
        XCTAssertEqual(state.cubePulseCount, initialPulses + 2)
    }

    @MainActor
    func testAutoCompileRespectsManualDefaultAndAutoModeWithSecretGuard() async {
        let state = AppState(usePersistence: false)
        state.useMockMode = true
        XCTAssertEqual(state.triggerMode, .manual)

        // Default Manual mode should NOT auto-compile on paste
        state.prepareForShow()
        state.transcript = "make a promo post for Friday"
        state.handleTranscriptChange(from: "", to: state.transcript)
        try? await Task.sleep(for: .milliseconds(430))
        XCTAssertEqual(state.stage, .input)

        // Auto mode should block sensitive keys/tokens even when pasted
        state.triggerMode = .auto
        state.transcript = "AQ.Ab8RN6ExampleSecretKeyValue1234567890"
        state.handleTranscriptChange(from: "", to: state.transcript)
        try? await Task.sleep(for: .milliseconds(430))
        XCTAssertEqual(state.stage, .input)

        // Auto mode should auto-compile normal prompts after settle window
        state.transcript = "make a promo post for Friday"
        state.handleTranscriptChange(from: "", to: state.transcript)
        try? await Task.sleep(for: .milliseconds(430))
        XCTAssertEqual(state.stage, .compiling)
    }

    @MainActor
    func testAutoCompileCancelsDuringStreamingAndRunsAfterBulkCleanupPaste() async {
        let state = AppState(usePersistence: false)
        state.useMockMode = true
        state.triggerMode = .auto
        state.prepareForShow()

        // Simulate incremental streamed words from OpenWhispr (<= 5 chars delta each)
        state.transcript = "make"
        state.handleTranscriptChange(from: "", to: "make")
        state.transcript = "make a "
        state.handleTranscriptChange(from: "make", to: "make a ")
        state.transcript = "make a slide"
        state.handleTranscriptChange(from: "make a ", to: "make a slide")

        try? await Task.sleep(for: .milliseconds(430))
        XCTAssertEqual(state.stage, .input)

        // Now OpenWhispr finishes cleanup and pastes the full polished prompt
        let cleaned = "Make a slide deck for tomorrow's product review."
        state.transcript = cleaned
        state.handleTranscriptChange(from: "make a slide", to: cleaned)
        try? await Task.sleep(for: .milliseconds(430))
        XCTAssertEqual(state.stage, .compiling)
    }

    func testSensitiveTextFilterBlocksKeysTokensAndURLs() {
        XCTAssertTrue(SensitiveTextFilter.isSensitiveOrNonPrompt("AIzaSyD-9xExampleSecretKeyValue1234567890"))
        XCTAssertTrue(SensitiveTextFilter.isSensitiveOrNonPrompt("AQ.Ab8RN6ExampleSecretKeyValue1234567890"))
        XCTAssertTrue(SensitiveTextFilter.isSensitiveOrNonPrompt("here is my key AQ.Ab8RN6ExampleSecretKeyValue1234567890"))
        XCTAssertTrue(SensitiveTextFilter.isSensitiveOrNonPrompt("sk-proj-abc1234567890def123456"))
        XCTAssertTrue(SensitiveTextFilter.isSensitiveOrNonPrompt("ghp_1234567890abcdefghij1234567890"))
        XCTAssertTrue(SensitiveTextFilter.isSensitiveOrNonPrompt("GEMINI_API_KEY=AIza1234567890abcdef"))
        XCTAssertTrue(SensitiveTextFilter.isSensitiveOrNonPrompt("https://aistudio.google.com/apikey"))
        XCTAssertTrue(SensitiveTextFilter.isSensitiveOrNonPrompt("/Users/alex/Documents/secret.env"))
    }

    func testSensitiveTextFilterAllowsNormalPrompts() {
        XCTAssertFalse(SensitiveTextFilter.isSensitiveOrNonPrompt("make a slide deck for tomorrow's presentation"))
        XCTAssertFalse(SensitiveTextFilter.isSensitiveOrNonPrompt("fix the auth bug in my Swift API endpoint"))
        XCTAssertFalse(SensitiveTextFilter.isSensitiveOrNonPrompt("write a follow up email to the client"))
    }

    func testBackgroundAutoPopupEligibilityRequiresMultiWordNonSensitivePrompt() {
        XCTAssertFalse(SensitiveTextFilter.isEligibleForBackgroundAutoPopup("hello"))
        XCTAssertFalse(SensitiveTextFilter.isEligibleForBackgroundAutoPopup("AQ.Ab8RN6ExampleSecretKeyValue1234567890"))
        XCTAssertFalse(SensitiveTextFilter.isEligibleForBackgroundAutoPopup("https://example.com"))
        XCTAssertTrue(SensitiveTextFilter.isEligibleForBackgroundAutoPopup("make a slide deck for tomorrow"))
    }

    @MainActor
    func testAutoCompileDoesNotTriggerOnSingleCharTypingOrEditMode() async {
        let state = AppState(usePersistence: false)
        state.useMockMode = true
        state.triggerMode = .auto
        state.prepareForShow()
        state.transcript = "m"
        state.handleTranscriptChange(from: "", to: "m")

        try? await Task.sleep(for: .milliseconds(430))
        XCTAssertEqual(state.stage, .input)

        state.isEditingExistingTranscript = true
        state.transcript = "make a promo post for Friday"
        state.handleTranscriptChange(from: "", to: state.transcript)

        try? await Task.sleep(for: .milliseconds(430))
        XCTAssertEqual(state.stage, .input)
    }

    @MainActor
    func testOpenWhisprWatcherDetectsNewCompletedTranscription() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenWhisprWatcherTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dbURL = tempDir.appendingPathComponent("transcriptions.db")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }

        let createSQL = """
        PRAGMA journal_mode=WAL;
        CREATE TABLE transcriptions (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            text TEXT NOT NULL,
            status TEXT NOT NULL DEFAULT 'completed',
            deleted_at TEXT
        );
        INSERT INTO transcriptions (text, status) VALUES ('old transcription', 'completed');
        """
        XCTAssertEqual(sqlite3_exec(db, createSQL, nil, nil, nil), SQLITE_OK)

        let watcher = OpenWhisprWatcher(databaseURL: dbURL)
        var captured: [String] = []
        watcher.onNewTranscription = { text in
            captured.append(text)
        }
        watcher.start()
        defer { watcher.stop() }

        // Existing rows at start() must not replay
        watcher.checkForNewTranscriptions()
        XCTAssertTrue(captured.isEmpty)

        // New completed transcription should fire once
        let insertSQL = "INSERT INTO transcriptions (text, status) VALUES ('Make me an image of a neon Shiba Inu', 'completed');"
        XCTAssertEqual(sqlite3_exec(db, insertSQL, nil, nil, nil), SQLITE_OK)

        watcher.checkForNewTranscriptions()
        XCTAssertEqual(captured, ["Make me an image of a neon Shiba Inu"])

        // Checking again without new rows should not duplicate
        watcher.checkForNewTranscriptions()
        XCTAssertEqual(captured.count, 1)
    }

    @MainActor
    func testStopCompilingCancelsActiveRunCleanly() async {
        let state = AppState(usePersistence: false)
        state.useMockMode = true
        state.prepareForShow()

        state.transcript = "make a promo post"
        state.compile()
        XCTAssertTrue(state.isCompiling)

        state.stopCompiling()
        XCTAssertFalse(state.isCompiling)
        XCTAssertEqual(state.stage, .input)

        // Switching to Manual mode disables auto-compile
        state.triggerMode = .manual
        state.transcript = "make a slide deck for tomorrow"
        state.handleTranscriptChange(from: "", to: state.transcript)
        try? await Task.sleep(for: .milliseconds(430))
        XCTAssertEqual(state.stage, .input)
        XCTAssertFalse(state.isCompiling)
    }

    @MainActor
    func testGoDeeperStacksMultipleDepthsAndStepsBackCleanly() async {
        let state = AppState(usePersistence: false)
        state.useMockMode = true
        state.prepareForShow()
        state.transcript = "make me an image"

        let depth1 = MockDecisionProvider.compileSync(transcript: state.transcript)
        state.applyCompiledResult(depth1)
        state.filledInputs["image_subject"] = "a neon Shiba Inu"
        XCTAssertEqual(state.currentDepth, 1)
        XCTAssertFalse(state.canGoBackDepth)

        let depth1Prompt = state.composedPrompt
        XCTAssertTrue(depth1Prompt.contains("Depicting a neon Shiba Inu."))

        // Drill to Depth 2
        state.goDeeper(forceMock: true)
        try? await Task.sleep(for: .milliseconds(800))
        XCTAssertEqual(state.currentDepth, 2)
        XCTAssertTrue(state.canGoBackDepth)
        XCTAssertTrue(state.composedPrompt.contains("Depicting a neon Shiba Inu."))
        XCTAssertTrue(state.composedPrompt.contains("Lighting & Mood"))

        // Drill to Depth 3
        state.goDeeper(forceMock: true)
        try? await Task.sleep(for: .milliseconds(800))
        XCTAssertEqual(state.currentDepth, 3)
        XCTAssertTrue(state.composedPrompt.contains("Lighting & Mood"))
        XCTAssertTrue(state.composedPrompt.contains("Constraints"))

        // Step back cleanly to Depth 2 and Depth 1
        state.stepBackDepth()
        XCTAssertEqual(state.currentDepth, 2)
        XCTAssertFalse(state.composedPrompt.contains("Constraints"))

        state.stepBackDepth()
        XCTAssertEqual(state.currentDepth, 1)
        XCTAssertEqual(state.composedPrompt, depth1Prompt)
    }

    func testGeminiDeeperRequestBodyIncludesLockedContextAndAvoidsRepeats() throws {
        let body = GeminiService.buildDeeperRequestBody(
            rawTranscript: "make me an image",
            currentPrompt: "Generate an image.\n\n- Subject: A neon Shiba Inu.",
            alreadyDecidedCategories: ["Subject", "Style", "Aspect Ratio"],
            depth: 2,
            thinkingLevel: "LOW"
        )

        let encoded = try JSONEncoder().encode(body)
        let jsonString = try XCTUnwrap(String(data: encoded, encoding: .utf8))
        XCTAssertTrue(jsonString.contains("DEPTH LEVEL: 2"))
        XCTAssertTrue(jsonString.contains("Subject, Style, Aspect Ratio"))
        XCTAssertTrue(jsonString.contains("A neon Shiba Inu"))
    }

    func testPromptComposerStripsRedundantLabelFromMissingInputPrefix() {
        let slot = MissingInputSlot(
            id: "subject",
            label: "Subject",
            question: "What should the image be of?",
            placeholder: "e.g., A mountain cabin",
            promptPrefix: "Subject:"
        )
        let result = CompilationResult(
            rawTranscript: "make me an image",
            inferredGoal: "Generate an image",
            missingInputs: [slot],
            decisions: []
        )

        let composed = PromptComposer.compose(
            result: result,
            selections: [:],
            filledInputs: ["subject": "a glowing glass fox in snow"]
        )
        XCTAssertTrue(composed.contains("- Subject: A glowing glass fox in snow."))
        XCTAssertFalse(composed.contains("Subject: Subject:"))

        let resolved = PromptComposer.resolvedDecisions(
            result: result,
            selections: [:],
            filledInputs: ["subject": "a glowing glass fox in snow"],
            depth: 1
        )
        XCTAssertEqual(resolved.first?.text, "A glowing glass fox in snow.")
    }

    func testGeminiBodiesUsePointedPromptsAndConfiguredTemperatures() {
        let initialBody = GeminiService.buildRequestBody(transcript: "email my client we're 2 weeks late")
        XCTAssertEqual(initialBody.generationConfig.temperature, 0.5, accuracy: 0.001)
        let initialSystem = initialBody.systemInstruction.parts.first?.text ?? ""
        XCTAssertTrue(initialSystem.contains("Pointedness Rules:"))
        XCTAssertTrue(initialSystem.contains("Ban generic boilerplate"))

        let deeperBody = GeminiService.buildDeeperRequestBody(
            rawTranscript: "email my client we're 2 weeks late",
            currentPrompt: "Draft an email.",
            alreadyDecidedCategories: ["Frame"],
            depth: 2
        )
        XCTAssertEqual(deeperBody.generationConfig.temperature, 0.55, accuracy: 0.001)
        let deeperSystem = deeperBody.systemInstruction.parts.first?.text ?? ""
        XCTAssertTrue(deeperSystem.contains("2nd- or 3rd-order tradeoffs"))
    }

    func testCustomOptionComposesLiveAndShowsPlaceholderWhenEmpty() {
        let result = MockDecisionProvider.compileSync(transcript: "make an image of a cyberpunk cafe")
        guard let styleDecision = result.decisions.first else {
            return XCTFail("Expected decisions")
        }

        var selections = PromptComposer.defaultSelections(for: result)
        selections[styleDecision.id] = DecisionOption.customOptionID

        let emptyCustomPrompt = PromptComposer.compose(
            result: result,
            selections: selections,
            customInputs: [:]
        )
        XCTAssertTrue(emptyCustomPrompt.contains("- \(styleDecision.category): [\(styleDecision.question)]"))

        let filledCustomPrompt = PromptComposer.compose(
            result: result,
            selections: selections,
            customInputs: [styleDecision.id: "retro 1980s airbrushed synthwave poster"]
        )
        XCTAssertTrue(filledCustomPrompt.contains("- \(styleDecision.category): Retro 1980s airbrushed synthwave poster."))
    }

    @MainActor
    func testCustomOptionLocksIntoGoDeeperAndRestoresOnStepBack() async {
        let state = AppState(usePersistence: false)
        state.useMockMode = true
        state.prepareForShow()
        state.transcript = "make a Canva flyer for summer launch"

        let depth1 = MockDecisionProvider.compileSync(transcript: state.transcript)
        state.applyCompiledResult(depth1)
        let firstDecision = try! XCTUnwrap(depth1.decisions.first)

        state.selectCustomOption(for: firstDecision.id)
        state.customInputs[firstDecision.id] = "Square carousel for LinkedIn"

        let depth1Prompt = state.composedPrompt
        XCTAssertTrue(depth1Prompt.contains("- \(firstDecision.category): Square carousel for LinkedIn."))

        state.goDeeper(forceMock: true)
        try? await Task.sleep(for: .milliseconds(800))
        XCTAssertEqual(state.currentDepth, 2)
        XCTAssertTrue(state.composedPrompt.contains("- \(firstDecision.category): Square carousel for LinkedIn."))

        state.stepBackDepth()
        XCTAssertEqual(state.currentDepth, 1)
        XCTAssertEqual(state.selectedOptions[firstDecision.id], DecisionOption.customOptionID)
        XCTAssertEqual(state.customInputs[firstDecision.id], "Square carousel for LinkedIn")
        XCTAssertEqual(state.composedPrompt, depth1Prompt)
    }

    @MainActor
    func testKeyboardShortcutsSelectAndCycleCustomOption() {
        let state = AppState(usePersistence: false)
        state.useMockMode = true
        state.prepareForShow()

        let result = MockDecisionProvider.compileSync(transcript: "make a Canva flyer for summer launch")
        state.applyCompiledResult(result)
        let firstDecision = try! XCTUnwrap(result.decisions.first)
        XCTAssertEqual(state.focusedDecisionIndex, 0)

        // Pressing the shortcut index past the preset chips selects Custom ("Other") and requests focus.
        let customIndex = firstDecision.options.count
        state.selectOptionIndex(customIndex)
        XCTAssertEqual(state.selectedOptions[firstDecision.id], DecisionOption.customOptionID)
        XCTAssertEqual(state.customFocusTargetDecisionID, firstDecision.id)
        XCTAssertTrue(state.requestCustomFocusForFocusedDecisionIfNeeded())

        // Right arrow wraps from Custom back to the first preset option.
        state.cycleOptionForFocusedDecision(by: 1)
        XCTAssertEqual(state.selectedOptions[firstDecision.id], firstDecision.options.first?.id)

        // Left arrow wraps from first preset option back to Custom.
        state.cycleOptionForFocusedDecision(by: -1)
        XCTAssertEqual(state.selectedOptions[firstDecision.id], DecisionOption.customOptionID)

        // Typing custom text clears the empty-custom guard.
        state.customInputs[firstDecision.id] = "9:16 Reels cover"
        XCTAssertFalse(state.requestCustomFocusForFocusedDecisionIfNeeded())
    }

    func testCompactWireJSONDecodesIntoCompilationResultWithDeterministicIDs() throws {
        let wireJSON = """
        {
          "goal": "Draft a client delay update",
          "missing": [],
          "decisions": [
            {
              "cat": "Frame",
              "q": "How should we frame the delay?",
              "opts": [
                { "label": "Full Candor", "frag": "own the two-week delay directly without excuses" },
                { "label": "Offer Make-Good", "frag": "include a complimentary add-on to absorb friction" }
              ]
            }
          ]
        }
        """

        let decoded = try GeminiService.decodePayloadJSON(
            wireJSON,
            fallbackTranscript: "email my client we're 2 weeks late"
        )

        XCTAssertEqual(decoded.rawTranscript, "email my client we're 2 weeks late")
        XCTAssertEqual(decoded.inferredGoal, "Draft a client delay update")
        XCTAssertEqual(decoded.decisions.count, 1)
        XCTAssertEqual(decoded.decisions[0].id, "d_0_frame")
        XCTAssertEqual(decoded.decisions[0].defaultOptionId, "d_0_frame_o_0")
        XCTAssertEqual(decoded.decisions[0].options[1].id, "d_0_frame_o_1")
    }

    func testStreamingBriefParserIncrementallyEmitsCompletedCards() {
        let prefixBeforeAnyCard = #"{"goal":"Create an image","missing":[{"label":"Subject","q":"What should it"#
        XCTAssertNil(StreamingBriefParser.parsePartial(prefixBeforeAnyCard, fallbackTranscript: "make me an image"))

        let withMissingAndOneCard = """
        {"goal":"Create an image with {neon} accents","missing":[{"label":"Subject","q":"What should the image depict?","example":"e.g., a cyber cafe","prefix":"depicting"}],"decisions":[{"cat":"Style","q":"Which visual aesthetic?","opts":[{"label":"Cinematic","frag":"rendered as a cinematic photo"},{"label":"Anime","frag":"rendered as crisp anime"}]}
        """
        let partial1 = StreamingBriefParser.parsePartial(withMissingAndOneCard, fallbackTranscript: "make me an image")
        XCTAssertNotNil(partial1)
        XCTAssertEqual(partial1?.inferredGoal, "Create an image with {neon} accents")
        XCTAssertEqual(partial1?.resolvedMissingInputs.count, 1)
        XCTAssertEqual(partial1?.resolvedMissingInputs.first?.id, "missing_0_subject")
        XCTAssertEqual(partial1?.decisions.count, 1)
        XCTAssertEqual(partial1?.decisions.first?.id, "d_0_style")
    }

    @MainActor
    func testAppStateStreamingPreservesUserSelectionsAsMoreCardsArrive() {
        let state = AppState(usePersistence: false)
        state.prepareForShow()
        state.transcript = "email my client we're 2 weeks late"
        state.stage = .compiling

        let card0 = DecisionNudge(
            id: "d_0_frame",
            category: "Frame",
            question: "How to frame it?",
            options: [
                DecisionOption(id: "d_0_frame_o_0", label: "Full Candor", promptFragment: "own the delay cleanly"),
                DecisionOption(id: "d_0_frame_o_1", label: "Offer Make-Good", promptFragment: "offer a make-good credit")
            ],
            defaultOptionId: "d_0_frame_o_0"
        )
        let card1 = DecisionNudge(
            id: "d_1_cta",
            category: "Next Step",
            question: "What CTA?",
            options: [
                DecisionOption(id: "d_1_cta_o_0", label: "Sync Call", promptFragment: "propose a brief alignment call"),
                DecisionOption(id: "d_1_cta_o_1", label: "Async Sign-off", promptFragment: "ask for async email sign-off")
            ],
            defaultOptionId: "d_1_cta_o_0"
        )

        // Chunk 1 arrives: transitions to brief, keeps isStreamingDecisions true
        state.applyStreamingPartialResult(
            CompilationResult(rawTranscript: state.transcript, inferredGoal: "Draft delay update", decisions: [card0]),
            isFirstChunk: true
        )
        XCTAssertEqual(state.stage, .brief)
        XCTAssertTrue(state.isStreamingDecisions)
        XCTAssertFalse(state.showFullCompilingOverlay)

        // User flips card0 to option 1 while card1 is still streaming
        state.selectOption("d_0_frame_o_1", for: "d_0_frame")

        // Chunk 2 arrives + finishes: must preserve card0 selection and auto-select card1 default
        state.finishStreamingResult(
            CompilationResult(rawTranscript: state.transcript, inferredGoal: "Draft delay update", decisions: [card0, card1])
        )
        XCTAssertFalse(state.isStreamingDecisions)
        XCTAssertEqual(state.selectedOptions["d_0_frame"], "d_0_frame_o_1")
        XCTAssertEqual(state.selectedOptions["d_1_cta"], "d_1_cta_o_0")
        XCTAssertTrue(state.composedPrompt.contains("Offer a make-good credit."))
        XCTAssertTrue(state.composedPrompt.contains("Propose a brief alignment call."))
    }

    @MainActor
    func testHexWatcherDetectsNewTranscriptionInWrappedAndArrayFormats() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("HexWatcherTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let historyURL = tempDir.appendingPathComponent("transcription_history.json")
        let initialJSON = """
        {
          "history": [
            { "id": "entry-1", "text": "old dictation", "timestamp": 100.0 }
          ]
        }
        """
        try initialJSON.data(using: .utf8)!.write(to: historyURL)

        let watcher = HexWatcher(historyURL: historyURL)
        var captured: [String] = []
        watcher.onNewTranscription = { text in
            captured.append(text)
        }
        watcher.start()
        defer { watcher.stop() }

        // Existing entries at start() must not replay
        watcher.checkForNewTranscriptions()
        XCTAssertTrue(captured.isEmpty)

        // New entry inserted at top of wrapped history (Hex newest-first pattern)
        let updatedWrappedJSON = """
        {
          "history": [
            { "id": "entry-2", "text": "Make a retro neon poster for Friday", "timestamp": 200.5 },
            { "id": "entry-1", "text": "old dictation", "timestamp": 100.0 }
          ]
        }
        """
        try updatedWrappedJSON.data(using: .utf8)!.write(to: historyURL)
        watcher.checkForNewTranscriptions()
        XCTAssertEqual(captured, ["Make a retro neon poster for Friday"])

        // Checking again without changes must not duplicate
        watcher.checkForNewTranscriptions()
        XCTAssertEqual(captured.count, 1)

        // Also support top-level array format with ISO timestamp
        let updatedArrayJSON = """
        [
          { "id": "entry-3", "text": "Refactor the auth middleware", "timestamp": "2026-12-17T12:00:00Z" },
          { "id": "entry-2", "text": "Make a retro neon poster for Friday", "timestamp": "2026-12-17T11:55:00Z" }
        ]
        """
        try updatedArrayJSON.data(using: .utf8)!.write(to: historyURL)
        watcher.checkForNewTranscriptions()
        XCTAssertEqual(captured.last, "Refactor the auth middleware")
        XCTAssertEqual(captured.count, 2)
    }

    func testOpenAIServiceBuildsStrictResponsesSchemaAndExtractsSSEDeltas() throws {
        let body = OpenAIService.buildRequestBody(
            model: ModelPreset.openaiGPT54Mini.modelId,
            instructions: GeminiService.systemPrompt,
            input: "email my client we're 2 weeks late",
            reasoningEffort: "low"
        )
        let encoded = try JSONEncoder().encode(body)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertEqual(json["model"] as? String, "gpt-5.4-mini")
        XCTAssertEqual(json["stream"] as? Bool, true)
        let reasoning = try XCTUnwrap(json["reasoning"] as? [String: Any])
        XCTAssertEqual(reasoning["effort"] as? String, "low")

        let textCfg = try XCTUnwrap(json["text"] as? [String: Any])
        let formatCfg = try XCTUnwrap(textCfg["format"] as? [String: Any])
        XCTAssertEqual(formatCfg["strict"] as? Bool, true)
        let schema = try XCTUnwrap(formatCfg["schema"] as? [String: Any])
        XCTAssertEqual(schema["additionalProperties"] as? Bool, false)

        let sseDeltaLine = #"data: {"type":"response.output_text.delta","delta":"{\"goal\":\"Draft"}"#
        XCTAssertEqual(OpenAIService.extractDeltaText(fromSSELine: sseDeltaLine), #"{"goal":"Draft"#)
        XCTAssertNil(OpenAIService.extractDeltaText(fromSSELine: #"data: {"type":"response.completed"}"#))
    }

    func testClaudeServiceBuildsStructuredOutputSchemaAndExtractsSSEDeltas() throws {
        let body = ClaudeService.buildRequestBody(
            model: ModelPreset.claudeHaiku55.modelId,
            systemPrompt: GeminiService.systemPrompt,
            userContent: "make me an image",
            temperature: 0.5
        )
        let encoded = try JSONEncoder().encode(body)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertEqual(json["model"] as? String, "claude-haiku-5-5")
        XCTAssertEqual(json["stream"] as? Bool, true)

        // Messages must end with user role (never assistant prefill alongside output_config)
        let messages = try XCTUnwrap(json["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.last?["role"] as? String, "user")

        let outputConfig = try XCTUnwrap(json["output_config"] as? [String: Any])
        let formatCfg = try XCTUnwrap(outputConfig["format"] as? [String: Any])
        XCTAssertEqual(formatCfg["type"] as? String, "json_schema")

        let sseDeltaLine = #"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"{\"goal\":\"Create"}}"#
        XCTAssertEqual(ClaudeService.extractDeltaText(fromSSELine: sseDeltaLine), #"{"goal":"Create"#)
        XCTAssertNil(ClaudeService.extractDeltaText(fromSSELine: #"data: {"type":"message_stop"}"#))
    }

    @MainActor
    func testAPIKeyStoreAndRecommendedPresetsSwitchCleanlyAcrossProviders() {
        let suiteName = "DecisionCompilerTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        XCTAssertEqual(APIKeyStore.resolvedKey(for: .openai, defaults: defaults, environment: [:]), nil)
        XCTAssertEqual(APIKeyStore.resolvedKey(for: .claude, defaults: defaults, environment: [:]), nil)

        APIKeyStore.setSavedKey("sk-openai-test-123", for: .openai, defaults: defaults)
        XCTAssertEqual(APIKeyStore.resolvedKey(for: .openai, defaults: defaults, environment: [:]), "sk-openai-test-123")
        XCTAssertEqual(APIKeyStore.keySourceDescription(for: .openai, defaults: defaults, environment: [:]), "Saved in app")

        let state = AppState(usePersistence: false)
        state.useMockMode = true
        state.saveAPIKeys(gemini: nil, openai: "sk-openai-live", claude: nil, preferredProvider: .openai, defaults: defaults)
        XCTAssertFalse(state.useMockMode)
        XCTAssertEqual(state.selectedModelPreset, .openaiGPT54Mini)

        state.saveAPIKeys(gemini: nil, openai: nil, claude: "sk-ant-live", preferredProvider: .claude, defaults: defaults)
        XCTAssertFalse(state.useMockMode)
        XCTAssertEqual(state.selectedModelPreset, .claudeHaiku55)
    }

    func testSubscriptionCLIBuildsExpectedArgumentsForClaudeCodexAndGemini() {
        let claudeArgs = SubscriptionCLIService.buildClaudeArguments(
            systemPrompt: "sys",
            userPrompt: "email client",
            schemaJSON: "{}"
        )
        XCTAssertTrue(claudeArgs.contains("-p"))
        XCTAssertTrue(claudeArgs.contains("--json-schema"))
        XCTAssertTrue(claudeArgs.contains("--no-session-persistence"))
        XCTAssertFalse(claudeArgs.contains("--bare")) // Never disable OAuth subscription auth

        let codexArgs = SubscriptionCLIService.buildCodexArguments(
            systemPrompt: "sys",
            userPrompt: "email client",
            schemaFilePath: "/tmp/schema.json",
            outputFilePath: "/tmp/out.json"
        )
        XCTAssertEqual(codexArgs.first, "exec")
        XCTAssertTrue(codexArgs.contains("--output-schema"))
        XCTAssertTrue(codexArgs.contains("/tmp/schema.json"))
        XCTAssertTrue(codexArgs.contains("--ephemeral"))

        let geminiArgs = SubscriptionCLIService.buildGeminiArguments(
            systemPrompt: "sys",
            userPrompt: "email client"
        )
        XCTAssertTrue(geminiArgs.contains("-p"))
        XCTAssertTrue(geminiArgs.contains("--output-format"))
        XCTAssertTrue(geminiArgs.contains("plan"))
    }

    func testSubscriptionCLIOutputParsingHandlesClaudeCodexAndGeminiEnvelopes() throws {
        let claudeEnvelope = """
        {
          "is_error": false,
          "structured_output": {
            "goal": "Draft a client delay email",
            "missing": [],
            "decisions": [
              {
                "cat": "Frame",
                "q": "How should we frame the delay?",
                "opts": [
                  { "label": "Full Candor", "frag": "own the two-week delay directly" },
                  { "label": "Offer Make-Good", "frag": "include a goodwill credit" }
                ]
              }
            ]
          }
        }
        """
        let claudeParsed = try SubscriptionCLIService.parseCLIOutput(
            claudeEnvelope,
            cli: .claude,
            fallbackTranscript: "email client"
        )
        XCTAssertEqual(claudeParsed.inferredGoal, "Draft a client delay email")
        XCTAssertEqual(claudeParsed.decisions.first?.category, "Frame")

        let codexRaw = """
        {"goal":"Make an image","missing":[{"label":"Subject","q":"What should it depict?","example":"e.g., neon fox","prefix":"depicting"}],"decisions":[{"cat":"Style","q":"Which visual style?","opts":[{"label":"Cinema","frag":"rendered cinematically"}]}]}
        """
        let codexParsed = try SubscriptionCLIService.parseCLIOutput(
            codexRaw,
            cli: .codex,
            fallbackTranscript: "make me an image"
        )
        XCTAssertEqual(codexParsed.resolvedMissingInputs.count, 1)
        XCTAssertEqual(codexParsed.decisions.count, 1)

        let geminiEnvelope = """
        Loading extension...
        {"response":"{\\"goal\\":\\"Create a Q4 deck\\",\\"missing\\":[],\\"decisions\\":[{\\"cat\\":\\"Narrative\\",\\"q\\":\\"What is the headline story?\\",\\"opts\\":[{\\"label\\":\\"Growth Wins\\",\\"frag\\":\\"lead with Q4 revenue growth\\"}]}]}"}
        """
        let geminiParsed = try SubscriptionCLIService.parseCLIOutput(
            geminiEnvelope,
            cli: .gemini,
            fallbackTranscript: "slide deck"
        )
        XCTAssertEqual(geminiParsed.inferredGoal, "Create a Q4 deck")
        XCTAssertEqual(geminiParsed.decisions.first?.options.first?.label, "Growth Wins")
    }

    @MainActor
    func testSelectingSubscriptionPresetSwitchesOutOfMockWithoutAPIKey() {
        let suiteName = "DecisionCompilerTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        let state = AppState(usePersistence: false)
        state.useMockMode = true

        // When CLI is installed, selecting a subscription switches out of Mock immediately with no API key dialog.
        state.selectModelPreset(.claudeSubscription, defaults: defaults, cliInstalled: { _ in true })
        XCTAssertFalse(state.useMockMode)
        XCTAssertFalse(state.isShowingAPIKeysSheet)
        XCTAssertEqual(state.selectedModelPreset, .claudeSubscription)
        XCTAssertEqual(state.activeCompilerLabel, "Claude Sub")

        // When CLI is missing, keep existing mode and show helpful toast.
        state.useMockMode = true
        state.selectModelPreset(.codexSubscription, defaults: defaults, cliInstalled: { _ in false })
        XCTAssertTrue(state.useMockMode)
        XCTAssertEqual(state.statusToast, "Install 'codex' CLI and sign in first")
    }

    @MainActor
    func testSuperwhisperWatcherWaitsForMetaJSONAndPrefersLLMResult() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SuperwhisperTests-\(UUID().uuidString)")
        let recordingsDir = tempDir.appendingPathComponent("recordings", isDirectory: true)
        try FileManager.default.createDirectory(at: recordingsDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let oldFolder = recordingsDir.appendingPathComponent("2026-12-17-old", isDirectory: true)
        try FileManager.default.createDirectory(at: oldFolder, withIntermediateDirectories: true)
        try Data(#"{"result":"old recording"}"#.utf8)
            .write(to: oldFolder.appendingPathComponent("meta.json"))

        let watcher = SuperwhisperWatcher(recordingsDirectory: recordingsDir)
        var captured: [String] = []
        watcher.onNewTranscription = { text in
            captured.append(text)
        }
        watcher.start()
        defer { watcher.stop() }

        // Pre-existing folders must not replay
        watcher.checkForNewTranscriptions()
        XCTAssertTrue(captured.isEmpty)

        // New folder created before meta.json finishes writing should wait without being skipped
        let newFolder = recordingsDir.appendingPathComponent("2026-12-17-new", isDirectory: true)
        try FileManager.default.createDirectory(at: newFolder, withIntermediateDirectories: true)
        watcher.checkForNewTranscriptions()
        XCTAssertTrue(captured.isEmpty)

        // Once meta.json arrives, prefer llmResult over raw result
        let metaURL = newFolder.appendingPathComponent("meta.json")
        try Data(#"{"result":"um write an email about launch","llmResult":"Write a launch announcement email."}"#.utf8)
            .write(to: metaURL)
        watcher.checkForNewTranscriptions()
        XCTAssertEqual(captured, ["Write a launch announcement email."])

        // Next poll must not duplicate
        watcher.checkForNewTranscriptions()
        XCTAssertEqual(captured.count, 1)
    }

    @MainActor
    func testWisprFlowWatcherDetectsNewHistoryRowsAndPrefersFormattedText() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("WisprFlowTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dbURL = tempDir.appendingPathComponent("flow.sqlite")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }

        let createSQL = """
        PRAGMA journal_mode=WAL;
        CREATE TABLE History (
            transcriptEntityId TEXT PRIMARY KEY,
            asrText TEXT,
            formattedText TEXT,
            editedText TEXT,
            status TEXT,
            isArchived INTEGER DEFAULT 0
        );
        INSERT INTO History (transcriptEntityId, asrText, formattedText, status, isArchived)
        VALUES ('ent-1', 'old raw', 'Old formatted text', 'formatted', 0);
        """
        XCTAssertEqual(sqlite3_exec(db, createSQL, nil, nil, nil), SQLITE_OK)

        let watcher = WisprFlowWatcher(databaseURL: dbURL)
        var captured: [String] = []
        watcher.onNewTranscription = { text in
            captured.append(text)
        }
        watcher.start()
        defer { watcher.stop() }

        watcher.checkForNewTranscriptions()
        XCTAssertTrue(captured.isEmpty)

        // Archived row should be ignored
        let insertArchived = """
        INSERT INTO History (transcriptEntityId, asrText, formattedText, status, isArchived)
        VALUES ('ent-arch', 'archived', 'Archived dictation', 'formatted', 1);
        """
        XCTAssertEqual(sqlite3_exec(db, insertArchived, nil, nil, nil), SQLITE_OK)
        watcher.checkForNewTranscriptions()
        XCTAssertTrue(captured.isEmpty)

        // New active row prefers formattedText over asrText
        let insertNew = """
        INSERT INTO History (transcriptEntityId, asrText, formattedText, status, isArchived)
        VALUES ('ent-2', 'make uh slide deck for q4', 'Make a Q4 strategy slide deck.', 'formatted', 0);
        """
        XCTAssertEqual(sqlite3_exec(db, insertNew, nil, nil, nil), SQLITE_OK)
        watcher.checkForNewTranscriptions()
        XCTAssertEqual(captured, ["Make a Q4 strategy slide deck."])

        watcher.checkForNewTranscriptions()
        XCTAssertEqual(captured.count, 1)
    }

    @MainActor
    func testClipboardAutoCaptureModeRulesRespectAutomaticAlwaysOnAndOff() {
        let state = AppState(usePersistence: false)

        state.clipboardAutoCaptureMode = .automatic
        XCTAssertTrue(state.shouldUseBackgroundClipboardCapture(hasNativeWatcher: false))
        XCTAssertFalse(state.shouldUseBackgroundClipboardCapture(hasNativeWatcher: true))

        state.clipboardAutoCaptureMode = .alwaysOn
        XCTAssertTrue(state.shouldUseBackgroundClipboardCapture(hasNativeWatcher: false))
        XCTAssertTrue(state.shouldUseBackgroundClipboardCapture(hasNativeWatcher: true))

        state.clipboardAutoCaptureMode = .off
        XCTAssertFalse(state.shouldUseBackgroundClipboardCapture(hasNativeWatcher: false))
        XCTAssertFalse(state.shouldUseBackgroundClipboardCapture(hasNativeWatcher: true))
    }

    func testGitHubSpecParsesRepoURLsTreeBlobAndShorthand() {
        let simple = GitHubSpec.parse("vercel/ai")
        XCTAssertEqual(simple?.owner, "vercel")
        XCTAssertEqual(simple?.repo, "ai")
        XCTAssertNil(simple?.branch)
        XCTAssertNil(simple?.subpath)
        XCTAssertEqual(simple?.canonicalLocator, "https://github.com/vercel/ai")

        let treeURL = GitHubSpec.parse("https://github.com/danyolio/decision-compiler/tree/main/Sources/DecisionCompiler")
        XCTAssertEqual(treeURL?.owner, "danyolio")
        XCTAssertEqual(treeURL?.repo, "decision-compiler")
        XCTAssertEqual(treeURL?.branch, "main")
        XCTAssertEqual(treeURL?.subpath, "Sources/DecisionCompiler")
        XCTAssertEqual(treeURL?.isBlob, false)

        let blobURL = GitHubSpec.parse("github.com/danyolio/decision-compiler/blob/main/README.md")
        XCTAssertEqual(blobURL?.branch, "main")
        XCTAssertEqual(blobURL?.subpath, "README.md")
        XCTAssertEqual(blobURL?.isBlob, true)

        XCTAssertNil(GitHubSpec.parse("https://example.com/foo/bar"))
        XCTAssertNil(GitHubSpec.parse("not a github repo"))
    }

    func testContextSecretRedactorAndFilePrioritizerSkipSecretsAndBuildDirs() {
        let raw = "key=AIzaSyD1234567890123456789012345 gh=ghp_1234567890abcdefghij1234567890"
        let redacted = ContextSecretRedactor.redact(raw)
        XCTAssertFalse(redacted.contains("AIzaSyD"))
        XCTAssertFalse(redacted.contains("ghp_1234"))
        XCTAssertTrue(redacted.contains("[REDACTED_SECRET]"))

        XCTAssertEqual(ContextFilePrioritizer.priorityScore(for: ".git/config"), 0)
        XCTAssertEqual(ContextFilePrioritizer.priorityScore(for: "node_modules/pkg/index.js"), 0)
        XCTAssertEqual(ContextFilePrioritizer.priorityScore(for: ".env.local"), 0)
        XCTAssertEqual(ContextFilePrioritizer.priorityScore(for: "Sources/DecisionCompiler/Config.swift"), 0)
        XCTAssertEqual(ContextFilePrioritizer.priorityScore(for: "README.md"), 1000)
        XCTAssertGreaterThan(
            ContextFilePrioritizer.priorityScore(for: "PRD.md"),
            ContextFilePrioritizer.priorityScore(for: "Sources/App.swift")
        )
    }

    func testContextLoaderReadsMarkdownAndLocalRepoDirectoryWithRedaction() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ContextLoaderTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let specURL = tempDir.appendingPathComponent("PRD.md")
        try Data("# Checkout Redesign\nGoal: Reduce drop-off in step 2.\nToken: sk-proj-123456789012345678901234".utf8)
            .write(to: specURL)

        let mdSource = try ContextLoader.loadLocalURL(specURL)
        XCTAssertEqual(mdSource.kind, .markdownFile)
        XCTAssertEqual(mdSource.title, "PRD.md")
        XCTAssertTrue(mdSource.content.contains("Checkout Redesign"))
        XCTAssertFalse(mdSource.content.contains("sk-proj-"))
        XCTAssertTrue(mdSource.content.contains("[REDACTED_SECRET]"))

        let srcDir = tempDir.appendingPathComponent("Sources")
        let ignoredDir = tempDir.appendingPathComponent("node_modules")
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: ignoredDir, withIntermediateDirectories: true)
        try Data("struct Router {}".utf8).write(to: srcDir.appendingPathComponent("Router.swift"))
        try Data("ignored module".utf8).write(to: ignoredDir.appendingPathComponent("lib.js"))
        try Data("SECRET=123".utf8).write(to: tempDir.appendingPathComponent(".env"))

        let folderSource = try ContextLoader.loadLocalURL(tempDir)
        XCTAssertEqual(folderSource.kind, .localFolder)
        XCTAssertTrue(folderSource.content.contains("PRD.md"))
        XCTAssertTrue(folderSource.content.contains("Router.swift"))
        XCTAssertFalse(folderSource.content.contains("ignored module"))
        XCTAssertFalse(folderSource.content.contains("SECRET=123"))
    }

    func testContextPromptBuilderAndModelEscalation() {
        XCTAssertEqual(ContextPromptBuilder.systemPrompt(base: "BASE", hasContext: false), "BASE")
        XCTAssertTrue(
            ContextPromptBuilder.systemPrompt(base: "BASE", hasContext: true)
                .contains("ATTACHED CONTEXT RULES")
        )

        let source = ContextSource(
            id: "md:/tmp/spec.md",
            kind: .markdownFile,
            title: "spec.md",
            subtitle: "/tmp",
            locator: "/tmp/spec.md",
            content: "Offline sync architecture using SQLite WAL.",
            characterCount: 40,
            loadedAt: Date(),
            sourceModificationDate: nil
        )
        let compiled = CompiledContext.build(from: [source])
        XCTAssertNotNil(compiled)

        let userPrompt = ContextPromptBuilder.userPrompt(transcript: "add conflict resolution", context: compiled)
        XCTAssertTrue(userPrompt.contains("CONTEXT SOURCE: spec.md"))
        XCTAssertTrue(userPrompt.contains("Offline sync architecture"))
        XCTAssertTrue(userPrompt.contains("add conflict resolution"))

        let claudeDefault = SubscriptionCLIService.buildClaudeArguments(systemPrompt: "S", userPrompt: "U", hasContext: false)
        let claudeContext = SubscriptionCLIService.buildClaudeArguments(systemPrompt: "S", userPrompt: "U", hasContext: true)
        XCTAssertTrue(claudeDefault.contains("haiku"))
        XCTAssertTrue(claudeContext.contains("sonnet"))
        XCTAssertTrue(claudeContext.contains("medium"))

        let codexContext = SubscriptionCLIService.buildCodexArguments(
            systemPrompt: "S",
            userPrompt: "U",
            schemaFilePath: "/tmp/s.json",
            outputFilePath: "/tmp/o.json",
            hasContext: true
        )
        XCTAssertTrue(codexContext.contains("model_reasoning_effort=\"medium\""))
    }

    @MainActor
    func testAppStateAutoUpgradesModelForContextAndPreservesContextAcrossShow() {
        let state = AppState(usePersistence: false)
        state.selectedModelPreset = .geminiFlashLite
        state.autoUpgradeModelForContext = true

        let suiteName = "ContextTestDefaults-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("AIzaTestKey1234567890", forKey: "DecisionCompiler.APIKey.gemini")
        defaults.set("sk-ant-TestKey1234567890", forKey: "DecisionCompiler.APIKey.claude")

        // Without context: stays on fast lightweight preset
        XCTAssertEqual(state.effectiveModelPreset(defaults: defaults), .geminiFlashLite)

        let source = ContextSource(
            id: "md:/tmp/architecture.md",
            kind: .markdownFile,
            title: "architecture.md",
            subtitle: "/tmp",
            locator: "/tmp/architecture.md",
            content: "Use strict Result types and immutable reducers.",
            characterCount: 48,
            loadedAt: Date(),
            sourceModificationDate: nil
        )
        state.upsertContextSource(source)

        // With context: automatically upgrades Flash-Lite -> 3.8 Flash
        XCTAssertEqual(state.effectiveModelPreset(defaults: defaults), .geminiFlash38)

        // Explicit deep override wins over auto-upgrade when available
        state.contextModelOverride = .claudeSonnet55
        XCTAssertEqual(state.effectiveModelPreset(defaults: defaults), .claudeSonnet55)

        // Disabling auto-upgrade falls back to base preset when no override is set
        state.contextModelOverride = nil
        state.autoUpgradeModelForContext = false
        XCTAssertEqual(state.effectiveModelPreset(defaults: defaults), .geminiFlashLite)

        // prepareForShow preserves pinned context sources
        state.isShowingContextSheet = true
        state.prepareForShow()
        XCTAssertFalse(state.isShowingContextSheet)
        XCTAssertEqual(state.contextSources.count, 1)
    }

    func testPromptHistoryStoreUpsertDeduplicatesCapsAndPersistsToDisk() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PromptHistoryTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let historyURL = tempDir.appendingPathComponent("prompt_history.json")
        var entries: [PromptHistoryEntry] = []

        let id1 = UUID()
        let first = PromptHistoryEntry(
            id: id1,
            createdAt: Date(),
            rawTranscript: "make me an image",
            enrichedPrompt: "Generate a photorealistic image.",
            depth: 1,
            modelLabel: "3.5 Flash-Lite",
            contextTitles: ["PRD.md"],
            compilationResult: nil,
            selectedOptions: [:],
            filledInputs: [:],
            customInputs: [:],
            lockedDecisions: []
        )
        PromptHistoryStore.upsert(first, into: &entries, maxEntries: 2)
        XCTAssertEqual(entries.count, 1)

        // Updating the same ID replaces in place instead of creating a duplicate
        let updatedFirst = PromptHistoryEntry(
            id: id1,
            createdAt: Date(),
            rawTranscript: "make me an image",
            enrichedPrompt: "Generate a cinematic oil painting.",
            depth: 2,
            modelLabel: "3.8 Flash",
            contextTitles: ["PRD.md"],
            compilationResult: nil,
            selectedOptions: [:],
            filledInputs: [:],
            customInputs: [:],
            lockedDecisions: []
        )
        PromptHistoryStore.upsert(updatedFirst, into: &entries, maxEntries: 2)
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].enrichedPrompt, "Generate a cinematic oil painting.")

        let second = PromptHistoryEntry(
            id: UUID(),
            createdAt: Date(),
            rawTranscript: "fix auth bug",
            enrichedPrompt: "Patch JWT expiry verification.",
            depth: 1,
            modelLabel: "Sonnet 5.5",
            contextTitles: [],
            compilationResult: nil,
            selectedOptions: [:],
            filledInputs: [:],
            customInputs: [:],
            lockedDecisions: []
        )
        let third = PromptHistoryEntry(
            id: UUID(),
            createdAt: Date(),
            rawTranscript: "slide deck",
            enrichedPrompt: "Build a Q4 review deck.",
            depth: 1,
            modelLabel: "Mock",
            contextTitles: [],
            compilationResult: nil,
            selectedOptions: [:],
            filledInputs: [:],
            customInputs: [:],
            lockedDecisions: []
        )
        PromptHistoryStore.upsert(second, into: &entries, maxEntries: 2)
        PromptHistoryStore.upsert(third, into: &entries, maxEntries: 2)
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[0].rawTranscript, "slide deck")

        PromptHistoryStore.save(entries, to: historyURL)
        let reloaded = PromptHistoryStore.load(from: historyURL)
        XCTAssertEqual(reloaded.count, 2)
        XCTAssertEqual(PromptHistoryStore.filter(reloaded, query: "JWT").count, 1)
        XCTAssertEqual(PromptHistoryStore.filter(reloaded, query: "sonnet").count, 1)
    }

    @MainActor
    func testAppStateRecordsUpdatesAndRestoresPromptHistoryEntries() {
        let state = AppState(usePersistence: false)
        state.transcript = "make a promo post"
        let compiled = MockDecisionProvider.compileSync(transcript: "make a promo post")
        state.applyCompiledResult(compiled)

        XCTAssertEqual(state.promptHistory.count, 1)
        let initialPrompt = state.composedPrompt

        // Flip a chip & copy -> updates the same entry in place without duplicating
        let firstDecision = compiled.decisions[0]
        state.selectOption(firstDecision.options[1].id, for: firstDecision.id)
        var clipboardOutput = ""
        state.onWriteClipboard = { clipboardOutput = $0 }
        state.copyPromptOnly()

        XCTAssertEqual(state.promptHistory.count, 1)
        XCTAssertNotEqual(state.promptHistory[0].enrichedPrompt, initialPrompt)
        XCTAssertEqual(clipboardOutput, state.composedPrompt)

        // prepareForShow resets workspace while preserving history
        let savedEntry = state.promptHistory[0]
        state.prepareForShow()
        XCTAssertEqual(state.stage, .input)
        XCTAssertEqual(state.promptHistory.count, 1)

        // restoreHistoryEntry brings back .brief with exact chip selection
        state.restoreHistoryEntry(savedEntry)
        XCTAssertEqual(state.stage, .brief)
        XCTAssertEqual(state.selectedOptions[firstDecision.id], firstDecision.options[1].id)

        state.deleteHistoryEntry(id: savedEntry.id)
        XCTAssertTrue(state.promptHistory.isEmpty)
    }

    func testLocalModelServiceBuildsOllamaAndOpenAICompatibleRequestsAndParsesStreams() throws {
        let ollamaBody = LocalModelService.buildOllamaChatBody(
            model: "gemma3:12b",
            systemPrompt: GeminiService.systemPrompt,
            userContent: "draft launch tweet",
            temperature: 0.45
        )
        let ollamaData = try JSONEncoder().encode(ollamaBody)
        let ollamaJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: ollamaData) as? [String: Any])
        XCTAssertEqual(ollamaJSON["model"] as? String, "gemma3:12b")
        XCTAssertEqual(ollamaJSON["stream"] as? Bool, true)
        let ollamaFormat = try XCTUnwrap(ollamaJSON["format"] as? [String: Any])
        XCTAssertEqual(ollamaFormat["additionalProperties"] as? Bool, false)

        let openAIBody = LocalModelService.buildOpenAICompatibleChatBody(
            model: "gemma-3-12b-it",
            systemPrompt: GeminiService.systemPrompt,
            userContent: "draft launch tweet",
            temperature: 0.45,
            includeResponseFormat: true
        )
        let openAIData = try JSONEncoder().encode(openAIBody)
        let openAIJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: openAIData) as? [String: Any])
        let respFormat = try XCTUnwrap(openAIJSON["response_format"] as? [String: Any])
        XCTAssertEqual(respFormat["type"] as? String, "json_schema")

        let ndjsonLine = #"{"model":"gemma3:12b","message":{"role":"assistant","content":"{\"goal\":\"Launch"},"done":false}"#
        XCTAssertEqual(LocalModelService.extractOllamaDelta(fromLine: ndjsonLine), #"{"goal":"Launch"#)

        let sseLine = #"data: {"choices":[{"delta":{"content":"\"missing\":[]"}}]}"#
        XCTAssertEqual(LocalModelService.extractOpenAICompatibleDelta(fromSSELine: sseLine), "\"missing\":[]")
        XCTAssertNil(LocalModelService.extractOpenAICompatibleDelta(fromSSELine: "data: [DONE]"))

        let unsorted = [
            LocalModelOption(runtime: .ollama, modelName: "nomic-embed-text:latest", baseURL: "http://127.0.0.1:11434"),
            LocalModelOption(runtime: .ollama, modelName: "qwen2.5:7b", baseURL: "http://127.0.0.1:11434"),
            LocalModelOption(runtime: .ollama, modelName: "gemma3:12b", baseURL: "http://127.0.0.1:11434")
        ]
        let sorted = LocalModelService.sortAndFilterDiscoveredModels(unsorted)
        XCTAssertEqual(sorted.map(\.modelName), ["gemma3:12b", "qwen2.5:7b"])
    }

    @MainActor
    func testAppStateSelectsAndUsesLocalModelWithoutCloudAPIKey() {
        let state = AppState(usePersistence: false)
        state.useMockMode = true

        let gemma = LocalModelOption(runtime: .ollama, modelName: "gemma3:12b", baseURL: "http://127.0.0.1:11434")
        state.selectLocalModel(gemma)

        XCTAssertFalse(state.useMockMode)
        XCTAssertEqual(state.selectedModelPreset, .localModel)
        XCTAssertEqual(state.localModelRuntime, .ollama)
        XCTAssertEqual(state.localModelName, "gemma3:12b")
        XCTAssertEqual(state.activeCompilerLabel, "gemma3:12b")

        // Attaching context keeps private local model selected unless an override is chosen
        let doc = ContextSource(
            id: "md:/tmp/private.md",
            kind: .markdownFile,
            title: "private.md",
            subtitle: "/tmp",
            locator: "/tmp/private.md",
            content: "Internal product notes.",
            characterCount: 23,
            loadedAt: Date(),
            sourceModificationDate: nil
        )
        state.upsertContextSource(doc)
        XCTAssertEqual(state.effectiveModelPreset(defaults: UserDefaults(suiteName: UUID().uuidString)!), .localModel)
        XCTAssertEqual(state.activeContextModelBadge, "gemma3:12b")
    }
}
