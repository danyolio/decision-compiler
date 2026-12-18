import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SplitGlassBriefView: View {
    @Bindable var state: AppState
    @FocusState private var isInputFocused: Bool
    @FocusState private var focusedMissingInputID: String?
    @FocusState private var focusedCustomDecisionID: String?
    @State private var copiedFlash = false
    @State private var isDropTargeted = false

    private let morphSpring = Animation.spring(response: 0.28, dampingFraction: 0.82)

    private var hasPromptText: Bool {
        !state.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 10) {
                statusBanner
                workspaceContainer
            }
            .padding(.horizontal, 28)
            .padding(.top, 26)
            .padding(.bottom, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .animation(morphSpring, value: state.stage)
        .animation(morphSpring, value: state.selectedOptions)
        .animation(morphSpring, value: state.focusedDecisionIndex)
        .animation(morphSpring, value: state.isRecompilingInPlace)
        .animation(morphSpring, value: state.isCompiling)
        .animation(morphSpring, value: state.showFullCompilingOverlay)
        .animation(morphSpring, value: state.isStreamingDecisions)
        .animation(morphSpring, value: state.isShowingAPIKeysSheet)
        .animation(morphSpring, value: state.isShowingContextSheet)
        .animation(morphSpring, value: state.isShowingHistorySheet)
        .animation(morphSpring, value: state.contextSources)
        .onAppear {
            if state.stage == .input {
                requestInputFocus()
            } else if state.stage == .brief {
                requestFirstMissingInputFocus()
            }
        }
        .onChange(of: state.focusRequestID) { _, _ in
            focusedMissingInputID = nil
            focusedCustomDecisionID = nil
            requestInputFocus()
        }
        .onChange(of: state.stage) { _, newStage in
            if newStage == .input {
                focusedMissingInputID = nil
                focusedCustomDecisionID = nil
                requestInputFocus()
            } else if newStage == .brief {
                requestFirstMissingInputFocus()
            }
        }
        .onChange(of: state.missingInputFocusID) { _, _ in
            if state.stage == .brief {
                focusedCustomDecisionID = nil
                requestFirstMissingInputFocus()
            }
        }
        .onChange(of: state.customFocusRequestID) { _, _ in
            if state.stage == .brief, let targetID = state.customFocusTargetDecisionID {
                requestCustomInputFocus(for: targetID)
            }
        }
        .onChange(of: focusedCustomDecisionID) { _, newValue in
            state.activeCustomFocusDecisionID = newValue
        }
    }

    // MARK: - Unified Full Workspace

    private var workspaceContainer: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)

        return VStack(spacing: 0) {
            topPromptBar
            if state.hasActiveContext {
                hairlineHorizontal
                attachedContextStrip
            }
            hairlineHorizontal

            ZStack {
                HStack(spacing: 0) {
                    leftPane
                        .frame(width: 484)

                    hairlineVertical

                    rightPromptPane
                        .frame(maxWidth: .infinity)
                }

                if state.showFullCompilingOverlay {
                    compilingOverlay
                        .transition(.opacity.combined(with: .scale(scale: 0.985)))
                }

                if state.isShowingAPIKeysSheet {
                    APIKeysSettingsOverlay(state: state)
                        .transition(.opacity.combined(with: .scale(scale: 0.985)))
                }

                if state.isShowingContextSheet {
                    ContextSettingsOverlay(state: state)
                        .transition(.opacity.combined(with: .scale(scale: 0.985)))
                }

                if state.isShowingHistorySheet {
                    PromptHistoryOverlay(state: state)
                        .transition(.opacity.combined(with: .scale(scale: 0.985)))
                }

                if isDropTargeted {
                    dropTargetOverlay
                        .transition(.opacity)
                }
            }
            .frame(maxHeight: .infinity)

            hairlineHorizontal
            workspaceFooter
        }
        .frame(width: 860, height: 510)
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDroppedFileProviders(providers)
        }
        .background {
            ZStack {
                VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow)
                Rectangle().fill(.ultraThinMaterial)
                LinearGradient(
                    colors: [
                        Color.white.opacity(0.14),
                        Color.white.opacity(0.02),
                        Color.clear
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
        .clipShape(shape)
        .overlay {
            shape
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.45),
                            Color.white.opacity(0.14),
                            Color.white.opacity(0.06)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        }
        .shadow(color: Color.black.opacity(0.28), radius: 26, x: 0, y: 14)
        .shadow(color: Color.black.opacity(0.10), radius: 4, x: 0, y: 2)
    }

    // MARK: - Top Prompt Bar (Single-Line, Never 2-Line Placeholder)

    private var topPromptBar: some View {
        HStack(spacing: 10) {
            BouncingCubeView(
                motionMode: state.isCompiling ? .excitedRoam : .gentleBounce,
                pulseToken: state.cubePulseCount,
                cubeSize: 21,
                roamWidth: 0
            )
            .frame(width: 34, height: 34)

            TextField("Dictate or type a prompt…", text: $state.transcript)
                .textFieldStyle(.plain)
                .font(.system(size: 15, weight: .regular))
                .focused($isInputFocused)
                .disabled(state.isCompiling)
                .onChange(of: state.transcript) { oldValue, newValue in
                    state.handleTranscriptChange(from: oldValue, to: newValue)
                }
                .onSubmit {
                    state.compile()
                }

            HStack(spacing: 6) {
                Button {
                    state.toggleHistorySheet()
                } label: {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(state.isShowingHistorySheet ? Color.accentColor : .secondary)
                        .frame(width: 24, height: 24)
                        .background(
                            Capsule(style: .continuous)
                                .fill(state.isShowingHistorySheet ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.06))
                        )
                }
                .buttonStyle(.plain)
                .fixedSize(horizontal: true, vertical: false)
                .help("Prompt History (⌘Y)")

                Button {
                    state.isShowingAPIKeysSheet = false
                    state.isShowingHistorySheet = false
                    state.isShowingContextSheet.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "paperclip")
                            .font(.system(size: 10.5, weight: .semibold))
                        if state.hasActiveContext {
                            Text("\(state.contextSources.count)")
                                .font(.system(size: 10.5, weight: .bold))
                                .lineLimit(1)
                        }
                    }
                    .foregroundStyle(state.hasActiveContext ? Color.accentColor : .secondary)
                    .padding(.horizontal, state.hasActiveContext ? 8 : 7)
                    .frame(minHeight: 24)
                    .background(
                        Capsule(style: .continuous)
                            .fill(state.hasActiveContext ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.06))
                    )
                }
                .buttonStyle(.plain)
                .fixedSize(horizontal: true, vertical: false)
                .help("Attach Markdown, local folder, or GitHub repo as context (⌘K)")

                Button {
                    state.toggleTriggerMode()
                } label: {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(state.isAutoMode ? Color.purple : Color.secondary.opacity(0.6))
                            .frame(width: 5.5, height: 5.5)
                        Text(state.triggerMode.label)
                            .font(.system(size: 10.5, weight: .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(state.isAutoMode ? Color.primary : .secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        Capsule(style: .continuous)
                            .fill(state.isAutoMode ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.07))
                    )
                }
                .buttonStyle(.plain)
                .fixedSize(horizontal: true, vertical: false)
                .help(state.isAutoMode ? "Auto mode: OpenWhispr auto-compiles (click for Manual)" : "Manual mode: click Compile or press Return")

                overflowSettingsMenu

                if state.isCompiling {
                    Button {
                        state.stopCompiling()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 9.5, weight: .bold))
                            Text("Stop")
                                .font(.system(size: 11, weight: .semibold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 27)
                        .background(
                            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                                .fill(Color.red.opacity(0.88))
                        )
                    }
                    .buttonStyle(.plain)
                    .fixedSize(horizontal: true, vertical: false)
                    .help("Stop running decision analysis (Esc)")
                } else {
                    Button {
                        state.compile()
                    } label: {
                        HStack(spacing: 4) {
                            Text(state.compilationResult != nil && state.transcript.trimmingCharacters(in: .whitespacesAndNewlines) == state.compilationResult?.rawTranscript ? "Redo" : "Compile")
                                .font(.system(size: 11, weight: .semibold))
                                .lineLimit(1)
                            Image(systemName: "return")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 27)
                        .background(
                            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                                .fill(Color.accentColor.opacity(hasPromptText ? 0.96 : 0.35))
                        )
                    }
                    .buttonStyle(.plain)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(!hasPromptText)
                    .help("Compile decisions (Return)")
                }

                Button {
                    state.cancelAndDismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(
                            Circle()
                                .fill(Color.primary.opacity(0.06))
                        )
                }
                .buttonStyle(.plain)
                .help("Close (Esc)")
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }

    // MARK: - Left & Right Panes

    @ViewBuilder
    private var leftPane: some View {
        if let result = state.compilationResult {
            VStack(spacing: 0) {
                depthBreadcrumbBar
                hairlineHorizontal

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 9) {
                        ForEach(Array(result.resolvedMissingInputs.enumerated()), id: \.element.id) { index, slot in
                            MissingInputCardView(
                                slot: slot,
                                text: missingInputBinding(for: slot.id),
                                focusBinding: $focusedMissingInputID,
                                onCommit: {
                                    focusedMissingInputID = nil
                                    state.cubePulseCount += 1
                                }
                            )
                            .modifier(
                                StaggeredRevealModifier(
                                    revealID: state.revealID,
                                    index: index,
                                    isStreaming: state.isStreamingDecisions
                                )
                            )
                        }

                        ForEach(Array(result.decisions.enumerated()), id: \.element.id) { index, decision in
                            let rowIsFocused = focusedMissingInputID == nil
                                && index == state.focusedDecisionIndex
                                && (focusedCustomDecisionID == nil || focusedCustomDecisionID == decision.id)

                            DecisionRowView(
                                decision: decision,
                                selectedOptionId: state.selectedOptions[decision.id] ?? decision.defaultOptionId,
                                isFocused: rowIsFocused,
                                customText: customInputBinding(for: decision.id),
                                customFocusBinding: $focusedCustomDecisionID,
                                onSelectOption: { optionId in
                                    focusedMissingInputID = nil
                                    focusedCustomDecisionID = nil
                                    state.selectOption(optionId, for: decision.id)
                                },
                                onSelectCustom: {
                                    focusedMissingInputID = nil
                                    state.selectCustomOption(for: decision.id, focusField: true)
                                },
                                onCommitCustom: {
                                    focusedCustomDecisionID = nil
                                    state.cubePulseCount += 1
                                },
                                onFocusRow: {
                                    focusedMissingInputID = nil
                                    if focusedCustomDecisionID != decision.id {
                                        focusedCustomDecisionID = nil
                                    }
                                    state.focusedDecisionIndex = index
                                }
                            )
                            .modifier(
                                StaggeredRevealModifier(
                                    revealID: state.revealID,
                                    index: result.resolvedMissingInputs.count + index,
                                    isStreaming: state.isStreamingDecisions
                                )
                            )
                        }

                        if state.isStreamingDecisions {
                            StreamingMoreCardsIndicator()
                                .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                    .padding(14)
                }
            }
        } else {
            emptyLeftPane
        }
    }

    private var depthBreadcrumbBar: some View {
        HStack(spacing: 8) {
            Text("DEPTH \(state.currentDepth)")
                .font(.system(size: 9.5, weight: .bold))
                .tracking(0.6)
                .lineLimit(1)
                .foregroundStyle(state.currentDepth > 1 ? Color.accentColor : .secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    Capsule(style: .continuous)
                        .fill(state.currentDepth > 1 ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.06))
                )

            if !state.lockedDecisions.isEmpty {
                Text("\(state.lockedDecisions.count) locked")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if state.canGoBackDepth {
                Button {
                    state.stepBackDepth()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("Back")
                            .font(.system(size: 10.5, weight: .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    )
                }
                .buttonStyle(.plain)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(state.isCompiling)
                .help("Go back to Depth \(state.currentDepth - 1) (⌘[)")
            }

            Button {
                state.goDeeper()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.down.right")
                        .font(.system(size: 9.5, weight: .bold))
                    Text("Go Deeper")
                        .font(.system(size: 10.5, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.accentColor.opacity(0.14))
                )
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: true, vertical: false)
            .disabled(state.isCompiling)
            .help("Lock current choices and surface deeper decisions (⌘D)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var emptyLeftPane: some View {
        let _ = state.apiKeyVersion
        return VStack(alignment: .leading, spacing: 14) {
            Spacer()

            VStack(alignment: .leading, spacing: 6) {
                Text("DECISION NUDGES")
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)

                Text(
                    state.isAutoMode
                        ? "Dictate with any Mac tool, select text + ⌥Space, or type above to extract decisions."
                        : "Dictate with any Mac tool, select text + ⌥Space, or type above, then press Return."
                )
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .lineSpacing(3)
            }

            VStack(alignment: .leading, spacing: 7) {
                Text("TRY AN EXAMPLE")
                    .font(.system(size: 9.5, weight: .bold))
                    .tracking(0.7)
                    .foregroundStyle(.tertiary)

                HStack(spacing: 7) {
                    exampleButton("Make me an image")
                    exampleButton("Slide deck for tomorrow")
                    exampleButton("Follow-up email")
                }
            }

            HStack(spacing: 8) {
                if !APIKeyStore.hasAnyConfiguredKey() {
                    Button {
                        state.isShowingAPIKeysSheet = true
                    } label: {
                        Label("Add Gemini, OpenAI, or Claude API Key…", systemImage: "key.fill")
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(Color.accentColor.opacity(0.12))
                                    .overlay(
                                        Capsule(style: .continuous)
                                            .strokeBorder(Color.accentColor.opacity(0.28), lineWidth: 0.8)
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                    .fixedSize(horizontal: true, vertical: false)
                }

                Button {
                    state.isShowingAPIKeysSheet = false
                    state.isShowingContextSheet = true
                } label: {
                    Label("Attach .md or GitHub repo (⌘K)", systemImage: "paperclip")
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.primary.opacity(0.065))
                                .overlay(
                                    Capsule(style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8)
                                )
                        )
                }
                .buttonStyle(.plain)
                .fixedSize(horizontal: true, vertical: false)
            }

            Spacer()
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func exampleButton(_ text: String) -> some View {
        Button {
            state.runExample(text)
        } label: {
            Text(text)
                .font(.system(size: 11.5, weight: .medium))
                .lineLimit(1)
                .foregroundStyle(.primary.opacity(0.86))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(0.065))
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8)
                        )
                )
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
    }

    private var rightPromptPane: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("LIVE ENRICHED PROMPT")
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)

                BouncingCubeView(
                    motionMode: state.isCompiling ? .excitedRoam : .idle,
                    pulseToken: state.cubePulseCount,
                    cubeSize: 20,
                    roamWidth: 0
                )
                .frame(width: 34, height: 30)

                Spacer()

                if !state.composedPrompt.isEmpty {
                    Button {
                        state.copyPromptOnly()
                        copiedFlash = true
                        Task {
                            try? await Task.sleep(for: .seconds(1.4))
                            copiedFlash = false
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: copiedFlash ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 10.5, weight: .medium))
                            Text(copiedFlash ? "Copied" : "Copy")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(copiedFlash ? Color.accentColor : .secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.primary.opacity(0.06))
                        )
                    }
                    .buttonStyle(.plain)
                    .help("Copy prompt (⌘C)")
                }
            }

            ScrollView(.vertical, showsIndicators: true) {
                if state.composedPrompt.isEmpty {
                    Text("Your compiled, enriched prompt will appear here live as you flip decision chips.")
                        .font(.system(size: 13))
                        .lineSpacing(4)
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                } else {
                    Text(state.composedPrompt)
                        .font(.system(size: 13, weight: .regular))
                        .lineSpacing(4)
                        .foregroundStyle(.primary.opacity(0.92))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(14)
                        .id(state.composedPrompt)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.8)
                    )
            )
        }
        .padding(14)
    }

    private var compilingOverlay: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .opacity(0.88)

            VStack(spacing: 14) {
                BouncingCubeView(
                    motionMode: .excitedRoam,
                    pulseToken: state.cubePulseCount,
                    cubeSize: 48,
                    roamWidth: 340
                )
                .frame(width: 520, height: 145)

                CompilingStatusStageView(
                    isGoingDeeper: state.isGoingDeeper,
                    targetDepth: state.currentDepth + 1,
                    hasContext: state.hasActiveContext,
                    modelBadge: state.hasActiveContext ? state.activeCompilerLabel : nil
                )

                Button {
                    state.stopCompiling()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 10, weight: .bold))
                        Text("Stop")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.red.opacity(0.88))
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Footer

    private var workspaceFooter: some View {
        HStack(spacing: 12) {
            HStack(spacing: 10) {
                keyHint("↑↓", label: "Row")
                keyHint("←→", label: "Flip")
                keyHint("⌘D", label: "Deeper")
                keyHint("Esc", label: state.isCompiling ? "Stop" : "Close")
            }
            .fixedSize(horizontal: true, vertical: false)

            Spacer(minLength: 8)

            if !state.accessibilityGranted {
                Button {
                    _ = OverlayPanelController.isAccessibilityTrusted(prompt: true)
                    OverlayPanelController.openAccessibilitySettings()
                } label: {
                    Label("Auto-Paste", systemImage: "hand.raised.fill")
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.orange.opacity(0.12))
                        )
                }
                .buttonStyle(.plain)
                .fixedSize(horizontal: true, vertical: false)
                .help("Grant Accessibility access for simulated Cmd+V paste")
            }

            Button {
                state.cancelAndDismiss()
            } label: {
                Text("Cancel")
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    )
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: true, vertical: false)

            Button {
                state.goDeeper()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text("Go Deeper")
                        .lineLimit(1)
                    Text("⌘D")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .opacity(0.75)
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(state.compilationResult == nil || state.isCompiling ? Color.secondary.opacity(0.5) : Color.primary.opacity(0.9))
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.primary.opacity(0.08))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.7)
                        )
                )
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: true, vertical: false)
            .disabled(state.compilationResult == nil || state.isCompiling)
            .help("Lock current choices and surface deeper decisions (⌘D)")

            Button {
                state.pasteAndDismiss()
            } label: {
                HStack(spacing: 6) {
                    Text("Compile & Paste")
                        .lineLimit(1)
                    Text("↵")
                        .font(.system(size: 11, weight: .bold))
                        .opacity(0.85)
                }
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 6.5)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.accentColor.opacity(state.composedPrompt.isEmpty ? 0.35 : 1.0))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.28), lineWidth: 0.7)
                        )
                )
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: true, vertical: false)
            .disabled(state.composedPrompt.isEmpty)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var statusBanner: some View {
        if let errorMessage = state.errorMessage {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)

                Text(errorMessage)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.9))
                    .lineLimit(2)

                Spacer(minLength: 6)

                if !state.useMockMode {
                    Button("API Keys") {
                        state.isShowingAPIKeysSheet = true
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))

                    Button("Use Mock") {
                        state.compile(forceMock: true)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.accentColor.opacity(0.14)))

                    Button("Retry") {
                        state.compile()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(width: 860)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8)
            )
            .shadow(color: Color.black.opacity(0.16), radius: 12, x: 0, y: 6)
            .transition(.opacity.combined(with: .move(edge: .bottom)))
        } else if let toast = state.statusToast {
            Text(toast)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.primary.opacity(0.88))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule(style: .continuous))
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8)
                )
                .transition(.opacity)
        }
    }

    private var overflowSettingsMenu: some View {
        let _ = state.apiKeyVersion
        return Menu {
            ForEach(LLMProvider.allCases) { provider in
                let hasKey = APIKeyStore.hasKey(for: provider)
                Section(hasKey ? provider.displayName : "\(provider.displayName) (Needs Key)") {
                    ForEach(ModelPreset.presets(for: provider)) { preset in
                        Button {
                            state.selectModelPreset(preset)
                        } label: {
                            let title = hasKey ? preset.menuLabel : "\(preset.menuLabel) · Needs Key"
                            if !state.useMockMode && state.selectedModelPreset == preset {
                                Label(title, systemImage: "checkmark")
                            } else {
                                Text(title)
                            }
                        }
                    }
                }
            }

            Section("Subscriptions (Local CLI · No API Key)") {
                ForEach(ModelPreset.subscriptionPresets) { preset in
                    let cli = preset.subscriptionCLI!
                    let installed = SubscriptionCLIService.isInstalled(cli)
                    Button {
                        state.selectModelPreset(preset)
                    } label: {
                        let title = installed ? preset.menuLabel : "\(preset.menuLabel) · Not Installed"
                        if !state.useMockMode && state.selectedModelPreset == preset {
                            Label(title, systemImage: "checkmark")
                        } else {
                            Text(title)
                        }
                    }
                }
            }

            Section("Local Models (Ollama / LM Studio · Free)") {
                if state.discoveredLocalModels.isEmpty {
                    let configuredLabel = LocalModelOption.shortDisplayName(for: state.localModelName)
                    Button {
                        state.selectModelPreset(.localModel)
                    } label: {
                        let title = "Use \(configuredLabel) (\(state.localModelRuntime.shortName))"
                        if !state.useMockMode && state.selectedModelPreset == .localModel {
                            Label(title, systemImage: "checkmark")
                        } else {
                            Text(title)
                        }
                    }
                } else {
                    ForEach(state.discoveredLocalModels) { option in
                        Button {
                            state.selectLocalModel(option)
                        } label: {
                            let isSelected = !state.useMockMode
                                && state.selectedModelPreset == .localModel
                                && state.localModelRuntime == option.runtime
                                && state.localModelName == option.modelName
                            if isSelected {
                                Label(option.menuLabel, systemImage: "checkmark")
                            } else {
                                Text(option.menuLabel)
                            }
                        }
                    }
                }

                Button {
                    state.isShowingContextSheet = false
                    state.isShowingHistorySheet = false
                    state.isShowingAPIKeysSheet = true
                    state.refreshLocalModels()
                } label: {
                    Label("Configure / Detect Local Models…", systemImage: "cpu")
                }
            }

            Section("Offline") {
                Button {
                    state.useMockMode = true
                    state.errorMessage = nil
                } label: {
                    if state.useMockMode {
                        Label("Mock (Offline)", systemImage: "checkmark")
                    } else {
                        Text("Mock (Offline)")
                    }
                }
            }

            Divider()

            Section("Dictation Capture") {
                let watcherSummary = state.detectedDictationSources.isEmpty
                    ? "Universal (Selection + Clipboard)"
                    : state.detectedDictationSources.joined(separator: ", ")
                Text("Watchers: \(watcherSummary)")

                Menu("Background Clipboard: \(state.clipboardAutoCaptureMode.label)") {
                    ForEach(AppState.ClipboardAutoCaptureMode.allCases) { mode in
                        Button {
                            state.clipboardAutoCaptureMode = mode
                        } label: {
                            if state.clipboardAutoCaptureMode == mode {
                                Label(mode.label, systemImage: "checkmark")
                            } else {
                                Text(mode.label)
                            }
                        }
                    }
                }
            }

            Divider()

            Section("Context & Nuance") {
                Button {
                    state.toggleHistorySheet()
                } label: {
                    let historySuffix = state.promptHistory.isEmpty ? "" : " (\(state.promptHistory.count))"
                    Label("Prompt History…\(historySuffix) ⌘Y", systemImage: "clock.arrow.circlepath")
                }

                Button {
                    state.isShowingAPIKeysSheet = false
                    state.isShowingHistorySheet = false
                    state.isShowingContextSheet = true
                } label: {
                    let countSuffix = state.hasActiveContext ? " (\(state.contextSources.count))" : ""
                    Label("Context Sources (Markdown / GitHub)…\(countSuffix) ⌘K", systemImage: "paperclip")
                }

                Toggle("Auto-Upgrade Model for Context", isOn: $state.autoUpgradeModelForContext)
            }

            Divider()

            Button {
                state.isShowingContextSheet = false
                state.isShowingHistorySheet = false
                state.isShowingAPIKeysSheet = true
            } label: {
                Label("API Keys…", systemImage: "key.fill")
            }

            Button {
                state.onRequestClipboardPaste?()
            } label: {
                Label("Paste Clipboard", systemImage: "doc.on.clipboard")
            }

            if !state.accessibilityGranted {
                Button {
                    _ = OverlayPanelController.isAccessibilityTrusted(prompt: true)
                    OverlayPanelController.openAccessibilitySettings()
                } label: {
                    Label("Grant Auto-Paste Accessibility…", systemImage: "hand.raised.fill")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 26, height: 26)
                .background(
                    Circle()
                        .fill(Color.primary.opacity(0.07))
                )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize(horizontal: true, vertical: false)
        .help("Settings & Model (\(state.activeCompilerLabel))")
    }

    private func keyHint(_ key: String, label: String) -> some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(.primary.opacity(0.75))
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.primary.opacity(0.07))
                )
            Text(label)
                .font(.system(size: 10.5, weight: .regular))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var hairlineHorizontal: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.10))
            .frame(height: 0.8)
    }

    private var hairlineVertical: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.10))
            .frame(width: 0.8)
    }

    private func missingInputBinding(for slotID: String) -> Binding<String> {
        Binding(
            get: { state.filledInputs[slotID] ?? "" },
            set: { newValue in
                let oldWasEmpty = (state.filledInputs[slotID] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                state.filledInputs[slotID] = newValue
                let nowNonEmpty = !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                if oldWasEmpty && nowNonEmpty {
                    state.cubePulseCount += 1
                }
            }
        )
    }

    private func customInputBinding(for decisionID: String) -> Binding<String> {
        Binding(
            get: { state.customInputs[decisionID] ?? "" },
            set: { newValue in
                let oldWasEmpty = (state.customInputs[decisionID] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                state.customInputs[decisionID] = newValue
                let nowNonEmpty = !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                if oldWasEmpty && nowNonEmpty {
                    state.cubePulseCount += 1
                }
            }
        )
    }

    private func requestInputFocus() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(35))
            isInputFocused = true
        }
    }

    private func requestFirstMissingInputFocus() {
        guard let firstID = state.compilationResult?.resolvedMissingInputs.first?.id else {
            focusedMissingInputID = nil
            return
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(60))
            focusedMissingInputID = firstID
        }
    }

    private func requestCustomInputFocus(for decisionID: String) {
        isInputFocused = false
        focusedMissingInputID = nil
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(35))
            focusedCustomDecisionID = decisionID
        }
    }

    private var attachedContextStrip: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(state.contextSources) { source in
                        HStack(spacing: 5) {
                            Image(systemName: source.kind.systemImage)
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(Color.accentColor)

                            Text(source.title)
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)

                            Text(source.tokenLabel)
                                .font(.system(size: 9.5, weight: .regular))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)

                            Button {
                                state.removeContextSource(id: source.id)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 14, height: 14)
                            }
                            .buttonStyle(.plain)
                            .help("Remove \(source.title)")
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.primary.opacity(0.065))
                                .overlay(
                                    Capsule(style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.7)
                                )
                        )
                    }

                    Button {
                        state.isShowingAPIKeysSheet = false
                        state.isShowingContextSheet = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 20, height: 20)
                            .background(Circle().fill(Color.primary.opacity(0.06)))
                    }
                    .buttonStyle(.plain)
                    .help("Manage context sources (⌘K)")
                }
            }

            if let badge = state.activeContextModelBadge {
                Button {
                    state.isShowingAPIKeysSheet = false
                    state.isShowingContextSheet = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "brain.head.profile")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(badge)
                            .font(.system(size: 10.5, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(Color.purple)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.purple.opacity(0.13))
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(Color.purple.opacity(0.28), lineWidth: 0.7)
                            )
                    )
                }
                .buttonStyle(.plain)
                .fixedSize(horizontal: true, vertical: false)
                .help("Active model for nuanced context analysis (click to configure)")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.02))
    }

    private var dropTargetOverlay: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .opacity(0.90)

            VStack(spacing: 10) {
                Image(systemName: "doc.badge.plus")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(Color.accentColor)

                Text("Drop Markdown file or repo folder to attach as context")
                    .font(.system(size: 13.5, weight: .semibold))

                Text("Decisions will automatically ground in your specs & codebase.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            .padding(24)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    .foregroundStyle(Color.accentColor.opacity(0.65))
            )
            .padding(22)
        }
    }

    private func handleDroppedFileProviders(_ providers: [NSItemProvider]) -> Bool {
        let matching = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !matching.isEmpty else { return false }

        Task {
            var droppedURLs: [URL] = []
            for provider in matching {
                if let url = await loadDroppedFileURL(from: provider) {
                    droppedURLs.append(url)
                }
            }
            if !droppedURLs.isEmpty {
                await MainActor.run {
                    state.attachLocalURLs(droppedURLs)
                }
            }
        }
        return true
    }

    private func loadDroppedFileURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let data = item as? Data,
                   let url = URL(dataRepresentation: data, relativeTo: nil) {
                    continuation.resume(returning: url)
                } else if let url = item as? URL {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}

// MARK: - Subviews

private struct DecisionRowView: View {
    let decision: DecisionNudge
    let selectedOptionId: String
    let isFocused: Bool
    @Binding var customText: String
    var customFocusBinding: FocusState<String?>.Binding
    let onSelectOption: (String) -> Void
    let onSelectCustom: () -> Void
    let onCommitCustom: () -> Void
    let onFocusRow: () -> Void

    private var isCustomSelected: Bool {
        selectedOptionId == DecisionOption.customOptionID
    }

    private var trimmedCustomText: String {
        customText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isCustomFieldFocused: Bool {
        customFocusBinding.wrappedValue == decision.id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text(decision.category.uppercased())
                    .font(.system(size: 9.5, weight: .bold))
                    .tracking(0.6)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(isFocused ? Color.accentColor : .secondary)

                Text("·")
                    .foregroundStyle(.tertiary)

                Text(decision.question)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.86))
                    .lineLimit(1)
            }

            ChipFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                ForEach(Array(decision.options.enumerated()), id: \.element.id) { index, option in
                    DecisionChipButton(
                        label: option.label,
                        shortcutIndex: index + 1,
                        isSelected: option.id == selectedOptionId,
                        showShortcutHint: isFocused,
                        action: {
                            onSelectOption(option.id)
                        }
                    )
                }

                CustomChipButton(
                    shortcutIndex: decision.options.count + 1,
                    isSelected: isCustomSelected,
                    hasSavedCustomText: !trimmedCustomText.isEmpty,
                    showShortcutHint: isFocused,
                    action: onSelectCustom
                )
            }

            if isCustomSelected {
                HStack(spacing: 8) {
                    Image(systemName: "pencil")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)

                    TextField("Write your own \(decision.category.lowercased())…", text: $customText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, weight: .regular))
                        .focused(customFocusBinding, equals: decision.id)
                        .onSubmit(onCommitCustom)

                    if !trimmedCustomText.isEmpty && isCustomFieldFocused {
                        Button(action: onCommitCustom) {
                            Text("Done ↵")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 7.5)
                                .padding(.vertical, 3)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(Color.accentColor)
                                )
                        }
                        .buttonStyle(.plain)
                        .fixedSize(horizontal: true, vertical: false)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5.5)
                .background(
                    RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                                .strokeBorder(
                                    isCustomFieldFocused
                                        ? Color.accentColor.opacity(0.65)
                                        : (trimmedCustomText.isEmpty ? Color.orange.opacity(0.45) : Color.white.opacity(0.14)),
                                    lineWidth: 0.9
                                )
                        )
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isFocused ? Color.primary.opacity(0.065) : Color.primary.opacity(0.025))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(
                            isFocused ? Color.accentColor.opacity(0.42) : Color.white.opacity(0.10),
                            lineWidth: 0.9
                        )
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onTapGesture {
            onFocusRow()
        }
        .animation(.spring(response: 0.24, dampingFraction: 0.84), value: isCustomSelected)
    }
}

private struct CustomChipButton: View {
    let shortcutIndex: Int
    let isSelected: Bool
    let hasSavedCustomText: Bool
    let showShortcutHint: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if showShortcutHint {
                    Text("\(shortcutIndex)")
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .foregroundStyle(isSelected ? Color.white.opacity(0.85) : Color.secondary.opacity(0.75))
                }

                Image(systemName: "pencil")
                    .font(.system(size: 9.5, weight: .semibold))

                Text("Other")
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                if hasSavedCustomText && !isSelected {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 5, height: 5)
                }
            }
            .foregroundStyle(isSelected ? Color.white : Color.primary.opacity(0.78))
            .padding(.horizontal, 8.5)
            .padding(.vertical, 5)
            .background(
                Capsule(style: .continuous)
                    .fill(
                        isSelected
                            ? Color.accentColor.opacity(0.92)
                            : Color.primary.opacity(isHovered ? 0.11 : 0.05)
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(
                                isSelected ? Color.white.opacity(0.32) : Color.white.opacity(0.14),
                                lineWidth: 0.8
                            )
                    )
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

private struct DecisionChipButton: View {
    let label: String
    let shortcutIndex: Int
    let isSelected: Bool
    let showShortcutHint: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if showShortcutHint {
                    Text("\(shortcutIndex)")
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .foregroundStyle(isSelected ? Color.white.opacity(0.85) : Color.secondary.opacity(0.75))
                }

                Text(label)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundStyle(isSelected ? Color.white : Color.primary.opacity(0.88))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                Capsule(style: .continuous)
                    .fill(
                        isSelected
                            ? Color.accentColor.opacity(0.92)
                            : Color.primary.opacity(isHovered ? 0.12 : 0.065)
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(
                                isSelected ? Color.white.opacity(0.32) : Color.white.opacity(0.12),
                                lineWidth: 0.8
                            )
                    )
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

private struct MissingInputCardView: View {
    let slot: MissingInputSlot
    @Binding var text: String
    var focusBinding: FocusState<String?>.Binding
    let onCommit: () -> Void

    private var isEmpty: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var isFocused: Bool {
        focusBinding.wrappedValue == slot.id
    }

    private var accentTone: Color {
        isEmpty ? Color.orange : Color.accentColor
    }

    private var inputBorderColor: Color {
        isFocused ? accentTone.opacity(0.65) : Color.white.opacity(0.14)
    }

    private var cardStrokeColor: Color {
        accentTone.opacity(isFocused ? 0.48 : 0.24)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            headerRow
            inputFieldRow
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(accentTone.opacity(0.07))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(cardStrokeColor, lineWidth: 1)
                )
        )
    }

    private var headerRow: some View {
        HStack(spacing: 6) {
            Text(isEmpty ? "NEEDS DETAIL" : slot.label.uppercased())
                .font(.system(size: 9.5, weight: .bold))
                .tracking(0.6)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(accentTone)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    Capsule(style: .continuous)
                        .fill(accentTone.opacity(0.14))
                )

            Text(slot.question)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.primary.opacity(0.88))
                .lineLimit(1)
        }
    }

    private var inputFieldRow: some View {
        HStack(spacing: 8) {
            TextField(slot.placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5, weight: .regular))
                .focused(focusBinding, equals: slot.id)
                .onSubmit(onCommit)

            if !isEmpty && isFocused {
                Button(action: onCommit) {
                    Text("Done ↵")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.accentColor)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6.5)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(inputBorderColor, lineWidth: 0.9)
                )
        )
    }
}

private struct ChipFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 6
    var verticalSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? 420
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var lineHeight: CGFloat = 0
        var totalWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > 0 && currentX + size.width > maxWidth {
                totalWidth = max(totalWidth, currentX - horizontalSpacing)
                currentX = 0
                currentY += lineHeight + verticalSpacing
                lineHeight = 0
            }
            currentX += size.width + horizontalSpacing
            lineHeight = max(lineHeight, size.height)
        }

        totalWidth = max(totalWidth, max(0, currentX - horizontalSpacing))
        return CGSize(width: totalWidth, height: currentY + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > bounds.minX && currentX + size.width > bounds.maxX {
                currentX = bounds.minX
                currentY += lineHeight + verticalSpacing
                lineHeight = 0
            }

            subview.place(
                at: CGPoint(x: currentX, y: currentY),
                anchor: .topLeading,
                proposal: ProposedViewSize(size)
            )
            currentX += size.width + horizontalSpacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}

private struct VisualEffectBlur: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = .active
    }
}

private struct CompilingStatusStageView: View {
    let isGoingDeeper: Bool
    let targetDepth: Int
    var hasContext: Bool = false
    var modelBadge: String? = nil

    @State private var stageIndex: Int = 0
    @State private var progress: CGFloat = 0.06
    @State private var shimmerPhase: CGFloat = -0.35

    private var stageMessages: [String] {
        if isGoingDeeper {
            let lockedDepth = max(1, targetDepth - 1)
            return hasContext
                ? [
                    "Locking Depth \(lockedDepth) choices…",
                    "Cross-checking attached context…",
                    "Surfacing deeper nuanced tradeoffs…",
                    "Updating live brief…"
                ]
                : [
                    "Locking Depth \(lockedDepth) choices…",
                    "Hunting sharper tradeoffs…",
                    "Stress-testing edge cases…",
                    "Updating live brief…"
                ]
        }
        if hasContext {
            return [
                "Reading attached context…",
                "Finding nuanced forks…",
                "Weighing architecture & spec tradeoffs…",
                "Drafting grounded brief…"
            ]
        }
        return [
            "Reading your intent…",
            "Finding the sharpest forks…",
            "Weighing key tradeoffs…",
            "Drafting live brief…"
        ]
    }

    var body: some View {
        let messages = stageMessages
        let clampedIndex = min(stageIndex, max(0, messages.count - 1))

        VStack(spacing: 10) {
            ZStack {
                Text(messages[clampedIndex])
                    .id(clampedIndex)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.84))
                    .contentTransition(.opacity)
                    .transition(
                        .asymmetric(
                            insertion: .opacity.combined(with: .offset(y: 6)),
                            removal: .opacity.combined(with: .offset(y: -6))
                        )
                    )
            }
            .frame(height: 20)
            .clipped()

            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(Color.primary.opacity(0.10))

                GeometryReader { proxy in
                    let fillWidth = max(10, proxy.size.width * progress)
                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.accentColor.opacity(0.75),
                                    Color.accentColor,
                                    Color.purple.opacity(0.85)
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .overlay {
                            Capsule(style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            Color.clear,
                                            Color.white.opacity(0.55),
                                            Color.clear
                                        ],
                                        startPoint: UnitPoint(x: shimmerPhase - 0.25, y: 0.5),
                                        endPoint: UnitPoint(x: shimmerPhase + 0.25, y: 0.5)
                                    )
                                )
                        }
                        .frame(width: fillWidth)
                }
            }
            .frame(width: 210, height: 3.5)
            .clipShape(Capsule(style: .continuous))

            if let modelBadge {
                Text("Using \(modelBadge) for nuanced context")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: "\(isGoingDeeper)-\(targetDepth)-\(hasContext)") {
            stageIndex = 0
            progress = 0.06
            shimmerPhase = -0.35

            withAnimation(.easeOut(duration: 0.35)) {
                progress = 0.42
            }
            withAnimation(.linear(duration: 1.05).repeatForever(autoreverses: false)) {
                shimmerPhase = 1.35
            }

            try? await Task.sleep(for: .milliseconds(550))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                stageIndex = 1
            }
            withAnimation(.easeOut(duration: 1.95)) {
                progress = 0.88
            }

            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                stageIndex = 2
            }

            try? await Task.sleep(for: .milliseconds(850))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                stageIndex = 3
            }
        }
    }
}

private struct StreamingMoreCardsIndicator: View {
    var body: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
                .scaleEffect(0.75)

            Text("Finding more forks…")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)

            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.035))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.8)
                )
        )
    }
}

private struct StaggeredRevealModifier: ViewModifier {
    let revealID: UUID
    let index: Int
    let isStreaming: Bool

    @State private var revealed = false

    func body(content: Content) -> some View {
        content
            .opacity(revealed ? 1 : 0)
            .offset(y: revealed ? 0 : 10)
            .scaleEffect(revealed ? 1.0 : 0.98)
            .onAppear {
                triggerReveal()
            }
            .onChange(of: revealID) { _, _ in
                triggerReveal()
            }
    }

    private func triggerReveal() {
        var resetTransaction = Transaction()
        resetTransaction.disablesAnimations = true
        withTransaction(resetTransaction) {
            revealed = false
        }

        Task { @MainActor in
            await Task.yield()
            let delay = isStreaming ? 0 : Double(min(index, 8)) * 0.045
            withAnimation(.spring(response: 0.28, dampingFraction: 0.80).delay(delay)) {
                revealed = true
            }
        }
    }
}

private struct APIKeysSettingsOverlay: View {
    @Bindable var state: AppState

    @State private var geminiKey: String = ""
    @State private var openaiKey: String = ""
    @State private var claudeKey: String = ""
    @State private var preferredProvider: LLMProvider?
    @State private var localRuntime: LocalRuntimeKind = .ollama
    @State private var localBaseURL: String = LocalRuntimeKind.ollama.defaultBaseURL
    @State private var localModelName: String = "gemma3:12b"

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .opacity(0.92)
                .onTapGesture {
                    state.isShowingAPIKeysSheet = false
                }

            VStack(alignment: .leading, spacing: 8) {
                headerRow

                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Keys stay local on your Mac. Paste a cloud key, pick a signed-in subscription CLI, or connect Ollama / LM Studio.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                        cloudKeysSection
                        subscriptionsSection
                        localModelsSection
                    }
                }
                .frame(maxHeight: 365)

                footerRow
            }
            .padding(14)
            .frame(width: 572)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.24), lineWidth: 1)
                    )
            )
            .shadow(color: Color.black.opacity(0.24), radius: 20, x: 0, y: 10)
        }
        .onAppear {
            geminiKey = APIKeyStore.savedInAppKey(for: .gemini)
            openaiKey = APIKeyStore.savedInAppKey(for: .openai)
            claudeKey = APIKeyStore.savedInAppKey(for: .claude)
            preferredProvider = state.selectedModelPreset.provider
            localRuntime = state.localModelRuntime
            localBaseURL = state.localModelBaseURL
            localModelName = state.localModelName
            state.refreshLocalModels()
        }
    }

    private var headerRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "key.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.accentColor)

            Text("API Keys, Subscriptions & Local Models")
                .font(.system(size: 14, weight: .semibold))

            Spacer()

            Button {
                state.isShowingAPIKeysSheet = false
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Color.primary.opacity(0.06)))
            }
            .buttonStyle(.plain)
        }
    }

    private var cloudKeysSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            providerCard(provider: .gemini, text: $geminiKey)
            providerCard(provider: .openai, text: $openaiKey)
            providerCard(provider: .claude, text: $claudeKey)
        }
    }

    private var subscriptionsSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Or use your signed-in subscription CLI (no API key):")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)

            HStack(spacing: 7) {
                ForEach(ModelPreset.subscriptionPresets) { preset in
                    subscriptionPill(for: preset)
                }
            }
        }
        .padding(.top, 2)
    }

    @ViewBuilder
    private func subscriptionPill(for preset: ModelPreset) -> some View {
        let cli = preset.subscriptionCLI!
        let installed = SubscriptionCLIService.isInstalled(cli)
        let isSelected = !state.useMockMode && state.selectedModelPreset == preset
        Button {
            state.selectModelPreset(preset)
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(installed ? Color.green : Color.secondary.opacity(0.4))
                    .frame(width: 5.5, height: 5.5)
                Text(preset.shortLabel)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(
                isSelected
                    ? Color.white
                    : (installed ? Color.primary.opacity(0.88) : Color.secondary.opacity(0.6))
            )
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                Capsule(style: .continuous)
                    .fill(isSelected ? Color.accentColor : Color.primary.opacity(0.06))
            )
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .help(installed ? "Use \(cli.displayName) via `\(cli.cliName)` CLI" : "Install `\(cli.cliName)` CLI and run `\(cli.installHint)` first")
    }

    private var localModelsSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: "cpu")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.purple)

                Text("Local Models (Gemma / Ollama / LM Studio)")
                    .font(.system(size: 11.5, weight: .semibold))

                Spacer()

                if state.isDiscoveringLocalModels {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.7)
                } else {
                    Button {
                        state.saveLocalModelConfig(
                            runtime: localRuntime,
                            baseURL: localBaseURL,
                            modelName: localModelName,
                            activate: false
                        )
                        state.refreshLocalModels()
                    } label: {
                        Label("Detect", systemImage: "arrow.clockwise")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.primary.opacity(0.06)))
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 6) {
                Picker("Runtime", selection: $localRuntime) {
                    ForEach(LocalRuntimeKind.allCases) { kind in
                        Text(kind.shortName).tag(kind)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 106)
                .onChange(of: localRuntime) { oldVal, newVal in
                    let trimmed = localBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.isEmpty || trimmed == oldVal.defaultBaseURL {
                        localBaseURL = newVal.defaultBaseURL
                    }
                }

                TextField("http://127.0.0.1:11434", text: $localBaseURL)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11, design: .monospaced))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    )

                TextField("gemma3:12b / gemma4", text: $localModelName)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11, design: .monospaced))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(width: 150)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    )

                Button("Use Local") {
                    state.saveLocalModelConfig(
                        runtime: localRuntime,
                        baseURL: localBaseURL,
                        modelName: localModelName,
                        activate: true
                    )
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.purple.opacity(localModelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.35 : 0.92))
                )
                .disabled(localModelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if !state.discoveredLocalModels.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(state.discoveredLocalModels) { option in
                            discoveredLocalModelChip(option)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.purple.opacity(0.05))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.purple.opacity(0.18), lineWidth: 0.8)
                )
        )
    }

    private func discoveredLocalModelChip(_ option: LocalModelOption) -> some View {
        let isSelected = !state.useMockMode
            && state.selectedModelPreset == .localModel
            && state.localModelRuntime == option.runtime
            && state.localModelName == option.modelName

        return Button {
            localRuntime = option.runtime
            localBaseURL = option.baseURL
            localModelName = option.modelName
            state.selectLocalModel(option)
        } label: {
            Text(option.menuLabel)
                .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                .lineLimit(1)
                .foregroundStyle(isSelected ? Color.white : Color.primary.opacity(0.86))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    Capsule(style: .continuous)
                        .fill(isSelected ? Color.purple : Color.primary.opacity(0.07))
                )
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
    }

    private var footerRow: some View {
        HStack {
            Spacer()

            Button("Cancel") {
                state.isShowingAPIKeysSheet = false
            }
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            )

            Button("Save Keys") {
                state.saveLocalModelConfig(
                    runtime: localRuntime,
                    baseURL: localBaseURL,
                    modelName: localModelName,
                    activate: false
                )
                state.saveAPIKeys(
                    gemini: geminiKey,
                    openai: openaiKey,
                    claude: claudeKey,
                    preferredProvider: preferredProvider
                )
            }
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.accentColor)
            )
        }
        .padding(.top, 2)
    }

    private func providerCard(provider: LLMProvider, text: Binding<String>) -> some View {
        let externalSource = APIKeyStore.keySourceDescription(for: provider)
        let isSavedLocally = !text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasEffectiveKey = isSavedLocally || (externalSource != nil && externalSource != "Saved in app")
        let statusLabel: String = {
            if isSavedLocally { return "Saved" }
            if let externalSource, externalSource != "Saved in app" { return externalSource }
            return "Not Set"
        }()

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(provider.displayName)
                    .font(.system(size: 12, weight: .semibold))

                Text(statusLabel)
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(hasEffectiveKey ? Color.green : Color.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Capsule(style: .continuous)
                            .fill(hasEffectiveKey ? Color.green.opacity(0.14) : Color.primary.opacity(0.06))
                    )

                Spacer()

                Text(provider.recommendedNote)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            HStack(spacing: 8) {
                SecureField(provider.keyPlaceholder, text: text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, design: .monospaced))
                    .onChange(of: text.wrappedValue) { _, newValue in
                        if !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            preferredProvider = provider
                        }
                    }

                if isSavedLocally {
                    Button("Clear") {
                        text.wrappedValue = ""
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8)
                    )
            )
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.03))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.8)
                )
        )
    }
}

private struct ContextSettingsOverlay: View {
    @Bindable var state: AppState

    @State private var githubInput: String = ""

    private var availableContextModels: [ModelPreset] {
        ModelPreset.allCases.filter { preset in
            state.isPresetAvailable(preset)
        }
    }

    private var isGitHubInputEmpty: Bool {
        githubInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .opacity(0.92)
                .onTapGesture {
                    state.isShowingContextSheet = false
                }

            VStack(alignment: .leading, spacing: 10) {
                headerRow

                Text("Attach Markdown docs, a local repo folder, or a GitHub URL. Decisions stay grounded in your actual files.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                quickActionsRow
                githubInputRow

                if let contextError = state.contextErrorMessage {
                    Text(contextError)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }

                sourcesListSection
                modelEscalationSection
                footerRow
            }
            .padding(14)
            .frame(width: 586)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.24), lineWidth: 1)
                    )
            )
            .shadow(color: Color.black.opacity(0.24), radius: 20, x: 0, y: 10)
        }
    }

    private var headerRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "paperclip")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.accentColor)

            Text("Context Sources")
                .font(.system(size: 14, weight: .semibold))

            if state.hasActiveContext {
                Text("\(state.totalContextTokenLabel) / 11k tok")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.accentColor.opacity(0.14)))
            }

            Spacer()

            Button {
                state.isShowingContextSheet = false
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Color.primary.opacity(0.06)))
            }
            .buttonStyle(.plain)
        }
    }

    private var quickActionsRow: some View {
        HStack(spacing: 8) {
            Button {
                let urls = OverlayPanelController.presentContextFilePicker(allowDirectories: false)
                state.attachLocalURLs(urls)
            } label: {
                Label("Add Markdown / File…", systemImage: "doc.text.fill")
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(0.07))
                    )
            }
            .buttonStyle(.plain)

            Button {
                let urls = OverlayPanelController.presentContextFilePicker(allowDirectories: true)
                state.attachLocalURLs(urls)
            } label: {
                Label("Add Local Folder…", systemImage: "folder.fill")
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(0.07))
                    )
            }
            .buttonStyle(.plain)

            Spacer()

            if !state.contextSources.isEmpty {
                Button("Clear All") {
                    state.clearAllContextSources()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            }
        }
    }

    private var githubInputRow: some View {
        HStack(spacing: 7) {
            Image(systemName: "link")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)

            TextField("github.com/owner/repo or owner/repo", text: $githubInput)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .onSubmit {
                    submitGitHub()
                }

            if state.isLoadingContext {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.75)
            } else {
                Button("Fetch") {
                    submitGitHub()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.accentColor.opacity(isGitHubInputEmpty ? 0.35 : 0.95))
                )
                .disabled(isGitHubInputEmpty)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8)
                )
        )
    }

    @ViewBuilder
    private var sourcesListSection: some View {
        if state.contextSources.isEmpty {
            Text("No context attached yet — drag & drop any `.md` file or folder onto the window anytime.")
                .font(.system(size: 11.5))
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 10)
                .padding(.horizontal, 12)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.03))
                )
        } else {
            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: 6) {
                    ForEach(state.contextSources) { source in
                        sourceRow(source)
                    }
                }
            }
            .frame(maxHeight: 132)
        }
    }

    private func sourceRow(_ source: ContextSource) -> some View {
        HStack(spacing: 8) {
            Image(systemName: source.kind.systemImage)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(source.title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)

                Text(source.subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Text(source.tokenLabel)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(Color.primary.opacity(0.06)))

            Button {
                state.refreshContextSource(id: source.id)
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .help("Refresh \(source.title)")

            Button {
                state.removeContextSource(id: source.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .help("Remove \(source.title)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.7)
                )
        )
    }

    private var modelEscalationSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Toggle("Auto-upgrade model for nuanced context", isOn: $state.autoUpgradeModelForContext)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11.5, weight: .medium))

                Spacer()

                if let route = state.selectedModelPreset.contextUpgradeDescription,
                   state.autoUpgradeModelForContext,
                   state.contextModelOverride == nil {
                    Text("\(state.selectedModelPreset.shortLabel) → \(route)")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.purple)
                }
            }

            HStack(spacing: 8) {
                Text("Context Model:")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)

                Picker("Context Model", selection: $state.contextModelOverride) {
                    Text("Auto (Recommended)").tag(ModelPreset?.none)
                    ForEach(availableContextModels) { preset in
                        Text(preset.menuLabel).tag(Optional(preset))
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.small)

                Spacer()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.purple.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.purple.opacity(0.18), lineWidth: 0.8)
                )
        )
    }

    private var footerRow: some View {
        HStack {
            Spacer()

            Button("Done") {
                state.isShowingContextSheet = false
            }
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.accentColor)
            )
        }
    }

    private func submitGitHub() {
        let query = githubInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        state.attachGitHubRepo(query)
        githubInput = ""
    }
}

private struct PromptHistoryOverlay: View {
    @Bindable var state: AppState

    @State private var searchText: String = ""
    @State private var expandedEntryID: UUID? = nil
    @State private var copiedEntryID: UUID? = nil

    private var filteredEntries: [PromptHistoryEntry] {
        PromptHistoryStore.filter(state.promptHistory, query: searchText)
    }

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .opacity(0.92)
                .onTapGesture {
                    state.isShowingHistorySheet = false
                }

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.accentColor)

                    Text("Prompt History")
                        .font(.system(size: 14, weight: .semibold))

                    if !state.promptHistory.isEmpty {
                        Text("\(state.promptHistory.count)")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                    }

                    Spacer()

                    if !state.promptHistory.isEmpty {
                        Button("Clear All") {
                            state.clearPromptHistory()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    }

                    Button {
                        state.isShowingHistorySheet = false
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Color.primary.opacity(0.06)))
                    }
                    .buttonStyle(.plain)
                }

                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)

                    TextField("Search past prompts or transcripts…", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))

                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8)
                        )
                )

                if filteredEntries.isEmpty {
                    Text(
                        state.promptHistory.isEmpty
                            ? "No past enriched prompts saved yet — compile any prompt and it will appear here automatically."
                            : "No saved prompts match \"\(searchText)\"."
                    )
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 16)
                    .padding(.horizontal, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.primary.opacity(0.03))
                    )
                } else {
                    ScrollView(.vertical, showsIndicators: true) {
                        VStack(spacing: 8) {
                            ForEach(filteredEntries) { entry in
                                historyRow(entry)
                            }
                        }
                    }
                    .frame(maxHeight: 280)
                }

                HStack {
                    Spacer()

                    Button("Done") {
                        state.isShowingHistorySheet = false
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.accentColor)
                    )
                }
            }
            .padding(14)
            .frame(width: 640)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.24), lineWidth: 1)
                    )
            )
            .shadow(color: Color.black.opacity(0.24), radius: 20, x: 0, y: 10)
        }
    }

    private func historyRow(_ entry: PromptHistoryEntry) -> some View {
        let isExpanded = expandedEntryID == entry.id
        let isCopied = copiedEntryID == entry.id

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("\"\(entry.rawTranscript)\"")
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)

                Spacer(minLength: 6)

                if entry.depth > 1 {
                    Text("D\(entry.depth)")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                }

                if !entry.contextTitles.isEmpty {
                    Text(entry.contextTitles.prefix(2).joined(separator: ", "))
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.purple)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.purple.opacity(0.12)))
                }

                Text(entry.modelLabel)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))

                Text(Self.relativeTimeLabel(for: entry.createdAt))
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            Text(entry.enrichedPrompt)
                .font(.system(size: 11.5))
                .foregroundStyle(.primary.opacity(0.86))
                .lineSpacing(2.5)
                .lineLimit(isExpanded ? nil : 3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture {
                    expandedEntryID = isExpanded ? nil : entry.id
                }

            HStack(spacing: 7) {
                Button {
                    state.copyHistoryEntry(entry)
                    copiedEntryID = entry.id
                    Task {
                        try? await Task.sleep(for: .seconds(1.2))
                        if copiedEntryID == entry.id {
                            copiedEntryID = nil
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10, weight: .semibold))
                        Text(isCopied ? "Copied" : "Copy")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(isCopied ? Color.accentColor : .secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)

                Button {
                    state.restoreHistoryEntry(entry)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Open")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    state.deleteHistoryEntry(id: entry.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.tertiary)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .help("Delete from history")
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.primary.opacity(0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.8)
                )
        )
    }

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()

    private static func relativeTimeLabel(for date: Date) -> String {
        let seconds = Date().timeIntervalSince(date)
        if seconds < 45 {
            return "Just now"
        }
        return relativeFormatter.localizedString(for: date, relativeTo: Date())
    }
}
