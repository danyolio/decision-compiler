import AppKit
import SwiftUI
import XCTest
@testable import DecisionCompiler

final class ScreenshotGeneratorTests: XCTestCase {
    @MainActor
    func testGenerateREADMEScreenshots() throws {
        guard ProcessInfo.processInfo.environment["GENERATE_SCREENSHOTS"] == "1" else {
            return
        }

        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let outDir = repoRoot.appendingPathComponent("docs/screenshots", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        // 1. Hero: "create an image" with NEEDS DETAIL filled + Other custom write-in + Floating Cube Dock
        let heroState = makeHeroImageState()
        let heroView = ScreenshotScene(showDock: true) {
            SplitGlassBriefView(state: heroState)
        } dock: {
            FloatingCubeDockView(
                state: heroState,
                onOpenOverlay: {},
                onDragStarted: { .zero },
                onDragMoved: { _ in },
                onDragEnded: {}
            )
        }
        try renderSnapshot(
            view: heroView,
            size: CGSize(width: 960, height: 675),
            to: outDir.appendingPathComponent("hero-create-image.png")
        )

        // 2. Depth 2 ("Go Deeper"): "email my client we're 2 weeks late"
        let deeperState = makeDeeperEmailState()
        let deeperView = ScreenshotScene(showDock: false) {
            SplitGlassBriefView(state: deeperState)
        } dock: {
            EmptyView()
        }
        try renderSnapshot(
            view: deeperView,
            size: CGSize(width: 960, height: 600),
            to: outDir.appendingPathComponent("deeper-client-email.png")
        )
    }

    // MARK: - Sample States

    @MainActor
    private func makeHeroImageState() -> AppState {
        let state = AppState(usePersistence: false)
        state.prepareForShow()
        state.accessibilityGranted = true
        state.useMockMode = false
        state.selectedModelPreset = .geminiFlashLite
        state.triggerMode = .auto
        state.transcript = "create an image"

        let result = CompilationResult(
            rawTranscript: "create an image",
            inferredGoal: "Generate a compelling visual asset tailored to your exact creative requirements",
            missingInputs: [
                MissingInputSlot(
                    id: "missing_0_subject",
                    label: "Subject",
                    question: "What should the image depict?",
                    placeholder: "e.g., a cyberpunk ramen stall in rain",
                    promptPrefix: "depicting"
                )
            ],
            decisions: [
                DecisionNudge(
                    id: "d_0_art_style",
                    category: "Art Style",
                    question: "What visual medium should we use?",
                    options: [
                        DecisionOption(id: "d_0_o_0", label: "Cinematic Photo", promptFragment: "rendered as a cinematic photograph with shallow depth of field"),
                        DecisionOption(id: "d_0_o_1", label: "Vector Art", promptFragment: "designed as clean editorial vector art"),
                        DecisionOption(id: "d_0_o_2", label: "Oil Painting", promptFragment: "painted in textured impasto oil style")
                    ],
                    defaultOptionId: "d_0_o_0"
                ),
                DecisionNudge(
                    id: "d_1_palette",
                    category: "Color Palette",
                    question: "Which mood palette fits best?",
                    options: [
                        DecisionOption(id: "d_1_o_0", label: "Vibrant Neon", promptFragment: "lit with electric cyan and magenta highlights"),
                        DecisionOption(id: "d_1_o_1", label: "Muted Earth", promptFragment: "grounded muted earth tones with misty warm highlights"),
                        DecisionOption(id: "d_1_o_2", label: "Monochrome", promptFragment: "high-contrast black and white photography")
                    ],
                    defaultOptionId: "d_1_o_1"
                ),
                DecisionNudge(
                    id: "d_2_composition",
                    category: "Composition",
                    question: "How should the shot be framed?",
                    options: [
                        DecisionOption(id: "d_2_o_0", label: "Close-Up", promptFragment: "tight portrait framing focused on expression"),
                        DecisionOption(id: "d_2_o_1", label: "Wide Epic", promptFragment: "expansive wide-angle view emphasizing scale and atmosphere"),
                        DecisionOption(id: "d_2_o_2", label: "Dynamic Angle", promptFragment: "low-angle dynamic perspective")
                    ],
                    defaultOptionId: "d_2_o_1"
                )
            ]
        )

        state.applyCompiledResult(result)
        state.filledInputs["missing_0_subject"] = "a lonely astronaut sipping espresso on a misty rooftop"
        state.selectedOptions["d_0_art_style"] = DecisionOption.customOptionID
        state.customInputs["d_0_art_style"] = "35mm Kodak Portra 400 grain"
        state.focusedDecisionIndex = 0
        return state
    }

    @MainActor
    private func makeDeeperEmailState() -> AppState {
        let state = AppState(usePersistence: false)
        state.prepareForShow()
        state.accessibilityGranted = true
        state.useMockMode = false
        state.selectedModelPreset = .geminiFlashLite
        state.triggerMode = .auto
        state.transcript = "email my client we're 2 weeks late"

        let depth1Snapshot = AppState.DepthSnapshot(
            result: CompilationResult(rawTranscript: state.transcript, inferredGoal: "Draft a client delay email", decisions: []),
            selectedOptions: [:],
            filledInputs: [:],
            customInputs: [:],
            lockedDecisions: []
        )

        let depth2Result = CompilationResult(
            rawTranscript: state.transcript,
            inferredGoal: "Draft a transparent, recovery-first delay update with concrete concessions",
            decisions: [
                DecisionNudge(
                    id: "d2_0_pushback",
                    category: "Pushback",
                    question: "How to handle timeline skepticism?",
                    options: [
                        DecisionOption(id: "d2_0_o_0", label: "Weekly Demos", promptFragment: "commit to Tuesday and Friday milestone demos until delivery"),
                        DecisionOption(id: "d2_0_o_1", label: "Visible Buffer", promptFragment: "explicitly show the 3-day QA buffer built into the revised ETA"),
                        DecisionOption(id: "d2_0_o_2", label: "Ship Beta Now", promptFragment: "deliver a working staging preview this week while polishing edge cases")
                    ],
                    defaultOptionId: "d2_0_o_0"
                ),
                DecisionNudge(
                    id: "d2_1_opening",
                    category: "Opening Move",
                    question: "What should line one say?",
                    options: [
                        DecisionOption(id: "d2_1_o_0", label: "New Date First", promptFragment: "state the new delivery date in the very first sentence"),
                        DecisionOption(id: "d2_1_o_1", label: "Own Slip First", promptFragment: "open by taking direct accountability without excuses"),
                        DecisionOption(id: "d2_1_o_2", label: "Progress Lead", promptFragment: "open with completed milestones before noting the two-week shift")
                    ],
                    defaultOptionId: "d2_1_o_1"
                ),
                DecisionNudge(
                    id: "d2_2_exclusion",
                    category: "Explicit Cut",
                    question: "What should we omit?",
                    options: [
                        DecisionOption(id: "d2_2_o_0", label: "No Excuses", promptFragment: "skip lengthy internal postmortems and keep focus on recovery"),
                        DecisionOption(id: "d2_2_o_1", label: "No Blame", promptFragment: "do not mention subcontractor or dependency delays"),
                        DecisionOption(id: "d2_2_o_2", label: "Skip Fluff", promptFragment: "apologize cleanly once without over-apologizing")
                    ],
                    defaultOptionId: "d2_2_o_0"
                )
            ]
        )

        state.depthHistory = [depth1Snapshot]
        state.lockedDecisions = [
            LockedDecision(depth: 1, category: "Frame", text: "Own the two-week slip directly with a firm recovery schedule."),
            LockedDecision(depth: 1, category: "Make-Good", text: "Include complimentary launch QA support at no extra fee."),
            LockedDecision(depth: 1, category: "Next Step", text: "Propose a 15-minute alignment call tomorrow morning.")
        ]
        state.applyCompiledResult(depth2Result)
        return state
    }

    // MARK: - Retina Offscreen Window Capture

    @MainActor
    private func renderSnapshot<Content: View>(view: Content, size: CGSize, to outputURL: URL) throws {
        let hostingView = NSHostingView(rootView: view.preferredColorScheme(.dark))
        hostingView.appearance = NSAppearance(named: .darkAqua)
        hostingView.frame = NSRect(origin: .zero, size: size)

        let window = NSWindow(
            contentRect: NSRect(origin: CGPoint(x: -5000, y: -5000), size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: .darkAqua)
        window.isOpaque = true
        window.backgroundColor = NSColor.black
        window.contentView = hostingView
        window.layoutIfNeeded()

        // Let StaggeredRevealModifier springs and BouncingCubeView Canvas render cleanly.
        RunLoop.main.run(until: Date().addingTimeInterval(0.75))
        window.makeFirstResponder(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        hostingView.layoutSubtreeIfNeeded()

        let scale = 2
        let pixelWidth = Int(size.width) * scale
        let pixelHeight = Int(size.height) * scale

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelWidth,
            pixelsHigh: pixelHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw XCTSkip("Unable to create NSBitmapImageRep")
        }
        rep.size = size

        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
            throw XCTSkip("Unable to create NSGraphicsContext")
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        hostingView.cacheDisplay(in: hostingView.bounds, to: rep)
        NSGraphicsContext.restoreGraphicsState()

        window.orderOut(nil)

        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            throw XCTSkip("Failed to encode PNG")
        }
        try pngData.write(to: outputURL)
    }
}

private struct ScreenshotScene<MainContent: View, DockContent: View>: View {
    let showDock: Bool
    @ViewBuilder let main: MainContent
    @ViewBuilder let dock: DockContent

    var body: some View {
        ZStack {
            // Crisp dark desktop wallpaper backdrop so the frosted-glass window edges pop cleanly
            LinearGradient(
                colors: [
                    Color(red: 0.07, green: 0.08, blue: 0.14),
                    Color(red: 0.09, green: 0.11, blue: 0.20),
                    Color(red: 0.12, green: 0.09, blue: 0.22)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .overlay {
                Circle()
                    .fill(Color(red: 0.24, green: 0.45, blue: 0.95).opacity(0.24))
                    .frame(width: 520, height: 520)
                    .blur(radius: 110)
                    .offset(x: -220, y: -140)

                Circle()
                    .fill(Color(red: 0.62, green: 0.30, blue: 0.92).opacity(0.22))
                    .frame(width: 480, height: 480)
                    .blur(radius: 110)
                    .offset(x: 240, y: 120)
            }

            VStack(spacing: 14) {
                main
                    .fixedSize()

                if showDock {
                    dock
                        .fixedSize()
                }
            }
            .padding(.vertical, 24)
        }
    }
}
