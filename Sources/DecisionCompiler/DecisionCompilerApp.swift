import AppKit

@main
enum DecisionCompilerLauncher {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let appState = AppState()
    private lazy var panelController = OverlayPanelController(appState: appState)
    private lazy var dockController = FloatingCubeDockController(appState: appState) { [weak self] in
        self?.panelController.togglePanel()
    }
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()
        setupStatusItem()
        panelController.registerGlobalHotKey()
        dockController.showDock()
        print("Decision Compiler ready — floating cube dock active, press Option + Space anytime.")
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        appState.refreshAccessibilityStatus()
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Decision Compiler", action: #selector(quitApp), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }

    func applicationWillTerminate(_ notification: Notification) {
        panelController.unregisterGlobalHotKey()
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "Decision Compiler")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "Decision Compiler (⌥Space)"
        }

        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    func menuWillOpen(_ menu: NSMenu) {
        menu.removeAllItems()

        let openItem = NSMenuItem(
            title: "Open Decision Compiler (⌥Space)",
            action: #selector(openOverlay),
            keyEquivalent: ""
        )
        openItem.target = self
        menu.addItem(openItem)

        let pasteItem = NSMenuItem(
            title: "Paste & Compile Clipboard",
            action: #selector(pasteClipboardAndCompile),
            keyEquivalent: ""
        )
        pasteItem.target = self
        menu.addItem(pasteItem)

        let dockItem = NSMenuItem(
            title: "Show Floating Cube Dock",
            action: #selector(toggleDock),
            keyEquivalent: ""
        )
        dockItem.target = self
        dockItem.state = dockController.isDockVisible ? .on : .off
        menu.addItem(dockItem)

        menu.addItem(.separator())

        let manualTriggerItem = NSMenuItem(
            title: "Trigger: Manual (Press Return)",
            action: #selector(selectManualTrigger),
            keyEquivalent: ""
        )
        manualTriggerItem.target = self
        manualTriggerItem.state = appState.triggerMode == .manual ? .on : .off
        menu.addItem(manualTriggerItem)

        let autoTriggerItem = NSMenuItem(
            title: "Trigger: Auto (Dictation Auto-Compile)",
            action: #selector(selectAutoTrigger),
            keyEquivalent: ""
        )
        autoTriggerItem.target = self
        autoTriggerItem.state = appState.triggerMode == .auto ? .on : .off
        menu.addItem(autoTriggerItem)

        let dictationSummary = appState.detectedDictationSources.isEmpty
            ? "Dictation: Universal (⌥Space Selection + Clipboard)"
            : "Dictation: \(appState.detectedDictationSources.joined(separator: ", ")) · Ready"
        let dictationInfoItem = NSMenuItem(
            title: dictationSummary,
            action: nil,
            keyEquivalent: ""
        )
        dictationInfoItem.isEnabled = false
        menu.addItem(dictationInfoItem)

        menu.addItem(.separator())

        let mockItem = NSMenuItem(
            title: "Mode: Mock (Offline)",
            action: #selector(selectMockMode),
            keyEquivalent: ""
        )
        mockItem.target = self
        mockItem.state = appState.useMockMode ? .on : .off
        menu.addItem(mockItem)

        for provider in LLMProvider.allCases {
            let keyHint = APIKeyStore.hasKey(for: provider) ? "" : " (Needs Key)"
            for preset in ModelPreset.presets(for: provider) {
                let presetItem = NSMenuItem(
                    title: "\(preset.menuLabel)\(keyHint)",
                    action: #selector(selectModelPresetItem(_:)),
                    keyEquivalent: ""
                )
                presetItem.target = self
                presetItem.representedObject = preset.rawValue
                presetItem.state = (!appState.useMockMode && appState.selectedModelPreset == preset) ? .on : .off
                menu.addItem(presetItem)
            }
        }

        menu.addItem(.separator())

        for preset in ModelPreset.subscriptionPresets {
            let cli = preset.subscriptionCLI!
            let installedHint = SubscriptionCLIService.isInstalled(cli) ? "" : " (Not Installed)"
            let subItem = NSMenuItem(
                title: "\(preset.menuLabel)\(installedHint)",
                action: #selector(selectModelPresetItem(_:)),
                keyEquivalent: ""
            )
            subItem.target = self
            subItem.representedObject = preset.rawValue
            subItem.state = (!appState.useMockMode && appState.selectedModelPreset == preset) ? .on : .off
            menu.addItem(subItem)
        }

        menu.addItem(.separator())

        if appState.discoveredLocalModels.isEmpty {
            let configuredLabel = LocalModelOption.shortDisplayName(for: appState.localModelName)
            let localItem = NSMenuItem(
                title: "Local Model: \(configuredLabel) (\(appState.localModelRuntime.shortName))",
                action: #selector(selectModelPresetItem(_:)),
                keyEquivalent: ""
            )
            localItem.target = self
            localItem.representedObject = ModelPreset.localModel.rawValue
            localItem.state = (!appState.useMockMode && appState.selectedModelPreset == .localModel) ? .on : .off
            menu.addItem(localItem)
        } else {
            for option in appState.discoveredLocalModels {
                let item = NSMenuItem(
                    title: "Local: \(option.menuLabel)",
                    action: #selector(selectLocalModelItem(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = option
                let isSelected = !appState.useMockMode
                    && appState.selectedModelPreset == .localModel
                    && appState.localModelRuntime == option.runtime
                    && appState.localModelName == option.modelName
                item.state = isSelected ? .on : .off
                menu.addItem(item)
            }
        }

        let keysItem = NSMenuItem(
            title: "API Keys & Local Models…",
            action: #selector(openAPIKeysSettings),
            keyEquivalent: ""
        )
        keysItem.target = self
        menu.addItem(keysItem)

        menu.addItem(.separator())

        let trusted = OverlayPanelController.isAccessibilityTrusted(prompt: false)
        let axTitle = trusted
            ? "Accessibility: Granted (Auto-Paste Ready)"
            : "Grant Accessibility for Auto-Paste…"
        let axItem = NSMenuItem(
            title: axTitle,
            action: #selector(requestAccessibility),
            keyEquivalent: ""
        )
        axItem.target = self
        menu.addItem(axItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "Quit Decision Compiler",
            action: #selector(quitApp),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func openOverlay() {
        panelController.showPanel()
    }

    @objc private func pasteClipboardAndCompile() {
        panelController.pasteClipboardNow()
    }

    @objc private func toggleDock() {
        dockController.toggleDock()
    }

    @objc private func selectManualTrigger() {
        appState.triggerMode = .manual
    }

    @objc private func selectAutoTrigger() {
        appState.triggerMode = .auto
    }

    @objc private func selectMockMode() {
        appState.useMockMode = true
        appState.errorMessage = nil
    }

    @objc private func selectModelPresetItem(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String,
           let preset = ModelPreset(rawValue: raw) {
            let needsCloudKey = !preset.isSubscriptionPreset && !preset.isLocalModelPreset && !APIKeyStore.hasKey(for: preset.provider)
            if needsCloudKey && !panelController.isPanelVisible {
                panelController.showPanel(skipAutoClipboardCheck: true)
            }
            appState.selectModelPreset(preset)
        }
    }

    @objc private func selectLocalModelItem(_ sender: NSMenuItem) {
        if let option = sender.representedObject as? LocalModelOption {
            appState.selectLocalModel(option)
        }
    }

    @objc private func openAPIKeysSettings() {
        if !panelController.isPanelVisible {
            panelController.showPanel(skipAutoClipboardCheck: true)
        }
        appState.isShowingAPIKeysSheet = true
    }

    @objc private func requestAccessibility() {
        if !OverlayPanelController.isAccessibilityTrusted(prompt: true) {
            OverlayPanelController.openAccessibilitySettings()
        }
        appState.refreshAccessibilityStatus()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
