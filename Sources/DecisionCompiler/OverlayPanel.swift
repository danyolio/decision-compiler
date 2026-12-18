import AppKit
import ApplicationServices
import Carbon
import SwiftUI
import UniformTypeIdentifiers

final class FloatingOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        isMovableByWindowBackground = true
        animationBehavior = .none
    }
}

@MainActor
final class OverlayPanelController {
    private enum LayoutMetrics {
        static let workspaceSize = CGSize(width: 920, height: 580)
        static let bottomDockClearance: CGFloat = 82
    }

    let appState: AppState
    let clipboardWatcher = ClipboardWatcher()
    let dictationHub = DictationWatcherHub()
    private let panel: FloatingOverlayPanel
    private var previousApp: NSRunningApplication?
    private var anchorBottomCenter: CGPoint = .zero
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private var keyMonitor: Any?

    init(appState: AppState) {
        self.appState = appState
        let initialRect = NSRect(origin: .zero, size: LayoutMetrics.workspaceSize)
        self.panel = FloatingOverlayPanel(contentRect: initialRect)

        let hostingView = NSHostingView(rootView: SplitGlassBriefView(state: appState))
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = hostingView

        wireCallbacks()
        clipboardWatcher.start()
        dictationHub.start()
        appState.detectedDictationSources = dictationHub.detectedSources
    }

    func registerGlobalHotKey() {
        guard hotKeyRef == nil else { return }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData in
                guard let userData else { return noErr }
                let controller = Unmanaged<OverlayPanelController>.fromOpaque(userData).takeUnretainedValue()
                Task { @MainActor in
                    controller.togglePanel()
                }
                return noErr
            },
            1,
            &eventType,
            selfPtr,
            &eventHandlerRef
        )

        guard installStatus == noErr else {
            print("[DecisionCompiler] Failed to install Carbon hotkey handler: \(installStatus)")
            return
        }

        let hotKeyID = EventHotKeyID(signature: OSType(0x44434D50), id: 1) // 'DCMP'
        let registerStatus = RegisterEventHotKey(
            UInt32(kVK_Space),
            UInt32(optionKey),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )

        if registerStatus != noErr {
            print("[DecisionCompiler] Failed to register Option+Space hotkey: \(registerStatus)")
        }
    }

    func unregisterGlobalHotKey() {
        clipboardWatcher.stop()
        dictationHub.stop()
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }

    func togglePanel() {
        if panel.isVisible {
            dismiss(restoreFocus: true)
        } else {
            showPanel()
        }
    }

    var isPanelVisible: Bool {
        panel.isVisible
    }

    func showPanel(skipAutoClipboardCheck: Bool = false) {
        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApp = front
        }

        // Capture any highlighted text in the frontmost app BEFORE activating Decision Compiler.
        let selectedText = skipAutoClipboardCheck ? nil : FocusedTextCapture.captureSelectedTextFromFrontmostApp()

        appState.prepareForShow()

        let screen = activeScreen()
        anchorBottomCenter = computeAnchorBottomCenter(on: screen)
        let workspaceRect = frame(for: LayoutMetrics.workspaceSize, anchoredAtBottomCenter: anchorBottomCenter, on: screen)
        panel.setFrame(workspaceRect, display: true)

        panel.orderFrontRegardless()
        panel.makeKey()
        NSApp.activate(ignoringOtherApps: true)

        if !appState.useMockMode {
            let activePreset = appState.effectiveModelPreset()
            if !activePreset.isSubscriptionPreset && !activePreset.isLocalModelPreset && APIKeyStore.hasKey(for: activePreset.provider) {
                activePreset.provider.prewarmConnection()
            }
        }
        if appState.discoveredLocalModels.isEmpty {
            appState.refreshLocalModels()
        }

        installLocalKeyMonitor()

        if let selectedText {
            let shouldAuto = appState.triggerMode == .auto && !SensitiveTextFilter.isSensitiveOrNonPrompt(selectedText)
            appState.ingestClipboard(selectedText, autoCompile: shouldAuto, checkSensitive: false)
        } else if !skipAutoClipboardCheck,
                  appState.triggerMode == .auto,
                  let fresh = clipboardWatcher.freshUnconsumedText(maxAge: 20),
                  !SensitiveTextFilter.isSensitiveOrNonPrompt(fresh.text) {
            clipboardWatcher.markConsumed(changeCount: fresh.changeCount)
            appState.ingestClipboard(fresh.text, autoCompile: true)
        }
    }

    func pasteClipboardNow() {
        if !panel.isVisible {
            showPanel()
            if appState.stage != .input {
                return
            }
        }

        if let current = clipboardWatcher.currentClipboardText() {
            clipboardWatcher.markConsumed(changeCount: current.changeCount)
            let shouldAutoCompile = appState.triggerMode == .auto
            appState.ingestClipboard(current.text, autoCompile: shouldAutoCompile, checkSensitive: shouldAutoCompile)
        } else {
            appState.showToast("Clipboard has no new prompt text")
        }
    }

    func dismiss(restoreFocus: Bool) {
        removeLocalKeyMonitor()
        panel.orderOut(nil)

        if restoreFocus {
            previousApp?.activate()
        }
    }

    private func wireCallbacks() {
        appState.onStageLayoutChange = { [weak self] stage in
            self?.handleStageLayoutChange(stage)
        }

        appState.onPasteAndDismiss = { [weak self] prompt in
            self?.pasteAndDismiss(prompt: prompt)
        }

        appState.onCancelAndDismiss = { [weak self] in
            self?.dismiss(restoreFocus: true)
        }

        appState.onWriteClipboard = { [weak self] text in
            self?.clipboardWatcher.writeInternal(text)
        }

        appState.onRequestClipboardPaste = { [weak self] in
            self?.pasteClipboardNow()
        }

        dictationHub.onNewTranscription = { [weak self] text in
            self?.handleDictationTranscription(text)
        }

        clipboardWatcher.onExternalClipboardChange = { [weak self] text, changeCount in
            guard let self else { return }

            if !self.panel.isVisible {
                // Use configured background clipboard capture rule (fallback automatically when no native watcher is active).
                guard self.appState.shouldUseBackgroundClipboardCapture(hasNativeWatcher: self.dictationHub.hasNativeWatcher),
                      self.appState.triggerMode == .auto,
                      SensitiveTextFilter.isEligibleForBackgroundAutoPopup(text) else { return }

                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(240))
                    guard let self,
                          self.appState.triggerMode == .auto,
                          !self.panel.isVisible,
                          !self.clipboardWatcher.isConsumed(changeCount: changeCount) else { return }

                    self.clipboardWatcher.markConsumed(changeCount: changeCount)
                    self.showPanel(skipAutoClipboardCheck: true)
                    self.appState.ingestClipboard(text, autoCompile: true)
                }
                return
            }

            guard self.appState.stage == .input,
                  !self.appState.isEditingExistingTranscript else { return }

            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(240))
                guard let self,
                      self.panel.isVisible,
                      self.appState.stage == .input,
                      !self.appState.isEditingExistingTranscript,
                      !self.clipboardWatcher.isConsumed(changeCount: changeCount) else { return }

                self.clipboardWatcher.markConsumed(changeCount: changeCount)
                let shouldAuto = self.appState.triggerMode == .auto
                if shouldAuto && SensitiveTextFilter.isSensitiveOrNonPrompt(text) {
                    self.appState.showToast("Ignored clipboard secret/link in Auto mode")
                    return
                }

                let currentTranscript = self.appState.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
                if currentTranscript.isEmpty || !currentTranscript.contains(text) {
                    self.appState.ingestClipboard(text, autoCompile: shouldAuto, checkSensitive: shouldAuto)
                } else if shouldAuto {
                    self.appState.compile()
                }
            }
        }
    }

    private func handleDictationTranscription(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        // Do not clobber a fill-in detail field, API keys sheet, context sheet, or history sheet if active.
        if panel.isVisible && (appState.isShowingAPIKeysSheet || appState.isShowingContextSheet || appState.isShowingHistorySheet || (appState.stage == .brief && (panel.firstResponder is NSTextView))) {
            return
        }

        if appState.triggerMode == .auto {
            if !panel.isVisible {
                showPanel(skipAutoClipboardCheck: true)
            } else if appState.stage != .input {
                appState.returnToInput()
            }
            appState.ingestClipboard(trimmed, autoCompile: true)
        } else if panel.isVisible {
            if appState.stage == .brief {
                appState.returnToInput()
            }
            appState.ingestClipboard(trimmed, autoCompile: false, checkSensitive: false)
        }
    }

    private func handleStageLayoutChange(_ stage: AppState.Stage) {
        if panel.isVisible {
            anchorBottomCenter = CGPoint(x: panel.frame.midX, y: panel.frame.minY)
        }
    }

    private func pasteAndDismiss(prompt: String) {
        clipboardWatcher.writeInternal(prompt)

        let targetApp = previousApp
        dismiss(restoreFocus: false)
        targetApp?.activate()

        guard Self.isAccessibilityTrusted(prompt: false) else {
            _ = Self.isAccessibilityTrusted(prompt: true)
            return
        }

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(180))
            Self.simulateCommandV()
        }
    }

    private func installLocalKeyMonitor() {
        removeLocalKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel.isVisible, event.window === self.panel else {
                return event
            }
            return self.handleKeyDown(event) ? nil : event
        }
    }

    private func removeLocalKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    /// Returns `true` if the event was consumed by the overlay.
    private func handleKeyDown(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // Esc closes history/context/API keys sheet if open, cancels compiling if active, otherwise closes the overlay.
        if event.keyCode == 53 {
            if appState.isShowingHistorySheet {
                appState.isShowingHistorySheet = false
            } else if appState.isShowingContextSheet {
                appState.isShowingContextSheet = false
            } else if appState.isShowingAPIKeysSheet {
                appState.isShowingAPIKeysSheet = false
            } else if appState.isCompiling {
                appState.stopCompiling()
            } else {
                appState.cancelAndDismiss()
            }
            return true
        }

        // Cmd + K toggles Context Sources sheet.
        if Int(event.keyCode) == kVK_ANSI_K && flags.contains(.command) {
            appState.isShowingAPIKeysSheet = false
            appState.isShowingHistorySheet = false
            appState.isShowingContextSheet.toggle()
            return true
        }

        // Cmd + Y toggles Prompt History sheet.
        if Int(event.keyCode) == kVK_ANSI_Y && flags.contains(.command) {
            appState.toggleHistorySheet()
            return true
        }

        if appState.isShowingAPIKeysSheet || appState.isShowingContextSheet || appState.isShowingHistorySheet {
            return false
        }

        if appState.stage == .input {
            if (event.keyCode == 36 || event.keyCode == 76) && !flags.contains(.shift) {
                appState.compile()
                return true
            }
            return false
        }

        guard appState.stage == .brief else {
            return false
        }

        // Cmd + Return always pastes & dismisses even while editing a field.
        if (event.keyCode == 36 || event.keyCode == 76) && flags.contains(.command) {
            appState.pasteAndDismiss()
            return true
        }

        // Cmd + D drills one level deeper even while editing a field.
        if event.keyCode == 2 && flags.contains(.command) {
            appState.goDeeper()
            return true
        }

        // Cmd + [ steps back one depth level.
        if event.keyCode == 33 && flags.contains(.command) && appState.canGoBackDepth {
            appState.stepBackDepth()
            return true
        }

        // When typing inside a TextField, let normal typing/editing keys pass through.
        if panel.firstResponder is NSTextView {
            if appState.activeCustomFocusDecisionID != nil {
                if event.keyCode == 125 || (event.keyCode == 48 && !flags.contains(.shift)) {
                    panel.makeFirstResponder(nil)
                    appState.activeCustomFocusDecisionID = nil
                    appState.moveFocusedDecision(by: 1)
                    return true
                }
                if event.keyCode == 126 || (event.keyCode == 48 && flags.contains(.shift)) {
                    panel.makeFirstResponder(nil)
                    appState.activeCustomFocusDecisionID = nil
                    appState.moveFocusedDecision(by: -1)
                    return true
                }
            } else if event.keyCode == 125 || event.keyCode == 48 { // Down arrow or Tab exits to decision chips
                panel.makeFirstResponder(nil)
                appState.focusedDecisionIndex = 0
                return true
            }
            return false
        }

        switch event.keyCode {
        case 126: // Up arrow
            appState.moveFocusedDecision(by: -1)
            return true
        case 125: // Down arrow
            appState.moveFocusedDecision(by: 1)
            return true
        case 123: // Left arrow
            appState.cycleOptionForFocusedDecision(by: -1)
            return true
        case 124: // Right arrow
            appState.cycleOptionForFocusedDecision(by: 1)
            return true
        case 48: // Tab
            appState.moveFocusedDecision(by: flags.contains(.shift) ? -1 : 1)
            return true
        case 36, 76: // Return / Keypad Enter
            if appState.requestCustomFocusForFocusedDecisionIfNeeded() {
                return true
            }
            appState.pasteAndDismiss()
            return true
        case 8 where flags.contains(.command): // Cmd + C
            appState.copyPromptOnly()
            return true
        case 14 where flags.contains(.command): // Cmd + E
            appState.focusRequestID = UUID()
            return true
        case 15 where flags.contains(.command): // Cmd + R
            appState.recompile()
            return true
        case 18, 19, 20, 21, 23: // 1-5
            guard flags.isDisjoint(with: [.command, .control, .option]) else {
                return false
            }
            let indexMap: [UInt16: Int] = [18: 0, 19: 1, 20: 2, 21: 3, 23: 4]
            if let index = indexMap[event.keyCode] {
                appState.selectOptionIndex(index)
                return true
            }
            return false
        default:
            return false
        }
    }

    private func activeScreen() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        if let underCursor = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) {
            return underCursor
        }
        return NSScreen.main ?? NSScreen.screens[0]
    }

    private func computeAnchorBottomCenter(on screen: NSScreen) -> CGPoint {
        let visible = screen.visibleFrame
        return CGPoint(x: visible.midX, y: visible.minY + LayoutMetrics.bottomDockClearance)
    }

    private func frame(for size: CGSize, anchoredAtBottomCenter anchor: CGPoint, on screen: NSScreen) -> NSRect {
        let visible = screen.visibleFrame
        var originX = round(anchor.x - size.width / 2)
        var originY = round(anchor.y)

        originX = max(visible.minX + 12, min(originX, visible.maxX - size.width - 12))
        originY = max(visible.minY + 12, min(originY, visible.maxY - size.height - 12))

        return NSRect(x: originX, y: originY, width: size.width, height: size.height)
    }

    static func presentContextFilePicker(allowDirectories: Bool) -> [URL] {
        let picker = NSOpenPanel()
        picker.level = .modalPanel
        picker.canChooseFiles = !allowDirectories
        picker.canChooseDirectories = allowDirectories
        picker.allowsMultipleSelection = !allowDirectories
        picker.resolvesAliases = true
        picker.title = allowDirectories ? "Attach Local Repo or Folder" : "Attach Markdown or Spec File"
        picker.prompt = "Attach"

        if !allowDirectories {
            var allowed: [UTType] = [.plainText, .text, .sourceCode, .json]
            if let md = UTType(filenameExtension: "md") { allowed.insert(md, at: 0) }
            if let markdown = UTType(filenameExtension: "markdown") { allowed.insert(markdown, at: 0) }
            if let yaml = UTType(filenameExtension: "yaml") { allowed.append(yaml) }
            if let yml = UTType(filenameExtension: "yml") { allowed.append(yml) }
            picker.allowedContentTypes = allowed
        }

        NSApp.activate(ignoringOtherApps: true)
        guard picker.runModal() == .OK else { return [] }
        return picker.urls
    }

    static func isAccessibilityTrusted(prompt: Bool) -> Bool {
        if !prompt {
            return AXIsProcessTrusted()
        }
        let options = [("AXTrustedCheckOptionPrompt" as CFString): true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    static func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    private static func simulateCommandV() {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }
        let vKeyCode = CGKeyCode(kVK_ANSI_V)
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: false) else {
            return
        }

        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }
}
