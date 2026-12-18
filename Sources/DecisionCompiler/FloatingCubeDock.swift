import AppKit
import SwiftUI

final class FloatingCubeDockPanel: NSPanel {
    override var canBecomeKey: Bool { false }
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
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        animationBehavior = .none
    }
}

@MainActor
final class FloatingCubeDockController {
    private enum Metrics {
        static let panelSize = CGSize(width: 172, height: 88)
        static let originDefaultsKey = "DecisionCompiler.DockOrigin"
    }

    private let panel: FloatingCubeDockPanel
    private let appState: AppState
    private var moveObserver: NSObjectProtocol?

    var isDockVisible: Bool {
        panel.isVisible
    }

    init(appState: AppState, onOpenOverlay: @escaping () -> Void) {
        self.appState = appState
        let panel = FloatingCubeDockPanel(contentRect: NSRect(origin: .zero, size: Metrics.panelSize))
        self.panel = panel

        let hostingView = NSHostingView(
            rootView: FloatingCubeDockView(
                state: appState,
                onOpenOverlay: { [weak appState] in
                    appState?.cubePulseCount += 1
                    onOpenOverlay()
                },
                onDragStarted: { [weak panel] in
                    panel?.frame.origin ?? .zero
                },
                onDragMoved: { [weak panel] newOrigin in
                    panel?.setFrameOrigin(newOrigin)
                },
                onDragEnded: { [weak self] in
                    self?.saveOrigin()
                }
            )
        )
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = hostingView

        moveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.saveOrigin()
            }
        }
    }

    func showDock() {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let origin = restoredOrigin(on: screen) ?? defaultOrigin(on: screen)
        panel.setFrame(NSRect(origin: origin, size: Metrics.panelSize), display: true)
        panel.orderFrontRegardless()
    }

    func hideDock() {
        panel.orderOut(nil)
    }

    func toggleDock() {
        if panel.isVisible {
            hideDock()
        } else {
            showDock()
        }
    }

    private func defaultOrigin(on screen: NSScreen?) -> CGPoint {
        guard let visible = screen?.visibleFrame else {
            return CGPoint(x: 600, y: 24)
        }
        let x = round(visible.midX - Metrics.panelSize.width / 2)
        let y = visible.minY + 12
        return CGPoint(x: x, y: y)
    }

    private func restoredOrigin(on screen: NSScreen?) -> CGPoint? {
        guard let dict = UserDefaults.standard.dictionary(forKey: Metrics.originDefaultsKey),
              let x = dict["x"] as? Double,
              let y = dict["y"] as? Double else {
            return nil
        }

        let point = CGPoint(x: x, y: y)
        let allVisible = NSScreen.screens.map(\.visibleFrame)
        if let matching = allVisible.first(where: {
            $0.intersects(NSRect(origin: point, size: Metrics.panelSize))
        }) {
            return clamp(point, to: matching)
        }
        if let visible = screen?.visibleFrame {
            return clamp(point, to: visible)
        }
        return nil
    }

    private func clamp(_ point: CGPoint, to visible: CGRect) -> CGPoint {
        let x = max(visible.minX + 6, min(point.x, visible.maxX - Metrics.panelSize.width - 6))
        let y = max(visible.minY + 6, min(point.y, visible.maxY - Metrics.panelSize.height - 6))
        return CGPoint(x: x, y: y)
    }

    private func saveOrigin() {
        let origin = panel.frame.origin
        UserDefaults.standard.set(["x": origin.x, "y": origin.y], forKey: Metrics.originDefaultsKey)
    }
}

struct FloatingCubeDockView: View {
    @Bindable var state: AppState
    let onOpenOverlay: () -> Void
    let onDragStarted: () -> CGPoint
    let onDragMoved: (CGPoint) -> Void
    let onDragEnded: () -> Void

    @State private var isHovered = false
    @State private var dragStartMouse: CGPoint?
    @State private var dragStartOrigin: CGPoint?
    @State private var didDrag = false

    private var isBusy: Bool {
        state.isCompiling
    }

    private var rimColors: [Color] {
        if isBusy || state.isAutoMode {
            return [
                Color(red: 0.45, green: 0.78, blue: 1.00).opacity(0.85),
                Color(red: 0.74, green: 0.56, blue: 1.00).opacity(0.85),
                Color(red: 1.00, green: 0.56, blue: 0.80).opacity(0.75),
                Color(red: 0.45, green: 0.78, blue: 1.00).opacity(0.85)
            ]
        }
        return [
            Color.white.opacity(0.50),
            Color(red: 0.55, green: 0.82, blue: 1.00).opacity(0.38),
            Color.white.opacity(0.18),
            Color.white.opacity(0.42)
        ]
    }

    var body: some View {
        let pillShape = Capsule(style: .continuous)

        HStack(spacing: 8) {
            BouncingCubeView(
                motionMode: isBusy ? .excitedRoam : .gentleBounce,
                pulseToken: state.cubePulseCount,
                cubeSize: 23,
                roamWidth: 0,
                isInteractive: false
            )
            .frame(width: 40, height: 42)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(isBusy ? "Working…" : "Compile")
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                        .foregroundStyle(.primary.opacity(0.92))

                    Image(systemName: "sparkles")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(state.isAutoMode ? Color.purple : Color.accentColor)
                }

                Button {
                    state.toggleTriggerMode()
                } label: {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(state.isAutoMode ? Color.green : Color.secondary.opacity(0.65))
                            .frame(width: 5, height: 5)

                        Text(state.triggerMode.label)
                            .font(.system(size: 9.5, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(state.isAutoMode ? Color.primary : .secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(
                                state.isAutoMode
                                    ? Color.accentColor.opacity(0.22)
                                    : Color.primary.opacity(0.08)
                            )
                    )
                }
                .buttonStyle(.plain)
                .help(
                    state.isAutoMode
                        ? "Auto mode ON: click to switch to Manual"
                        : "Manual mode: click to switch to Auto"
                )
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.leading, 8)
        .padding(.trailing, 13)
        .padding(.vertical, 6)
        .frame(width: 138, height: 54)
        .background {
            ZStack {
                DockVisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow)
                pillShape.fill(.ultraThinMaterial)
                LinearGradient(
                    colors: [
                        Color.white.opacity(isHovered ? 0.18 : 0.10),
                        Color.clear
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
        .clipShape(pillShape)
        .overlay {
            pillShape
                .strokeBorder(
                    AngularGradient(
                        gradient: Gradient(colors: rimColors),
                        center: .center
                    ),
                    lineWidth: state.isAutoMode || isBusy ? 1.3 : 1.0
                )
        }
        .shadow(color: Color.black.opacity(0.26), radius: 14, x: 0, y: 8)
        .shadow(
            color: (state.isAutoMode ? Color.purple : Color.accentColor).opacity(isHovered ? 0.25 : 0.10),
            radius: 10,
            x: 0,
            y: 2
        )
        .scaleEffect(isHovered ? 1.03 : 1.0)
        .animation(.spring(response: 0.24, dampingFraction: 0.78), value: isHovered)
        .animation(.spring(response: 0.24, dampingFraction: 0.8), value: state.triggerMode)
        .contentShape(pillShape)
        .onHover { hovering in
            isHovered = hovering
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    let mouse = NSEvent.mouseLocation
                    if dragStartMouse == nil {
                        dragStartMouse = mouse
                        dragStartOrigin = onDragStarted()
                        didDrag = false
                        return
                    }
                    guard let startMouse = dragStartMouse, let startOrigin = dragStartOrigin else { return }
                    let dx = mouse.x - startMouse.x
                    let dy = mouse.y - startMouse.y
                    if !didDrag && hypot(dx, dy) > 4 {
                        didDrag = true
                    }
                    if didDrag {
                        onDragMoved(CGPoint(x: startOrigin.x + dx, y: startOrigin.y + dy))
                    }
                }
                .onEnded { _ in
                    if didDrag {
                        onDragEnded()
                    } else {
                        onOpenOverlay()
                    }
                    dragStartMouse = nil
                    dragStartOrigin = nil
                    didDrag = false
                }
        )
        .contextMenu {
            Button("Open Decision Compiler (⌥Space)") {
                onOpenOverlay()
            }
            Divider()
            Button(state.isAutoMode ? "Switch to Manual Mode" : "Switch to Auto Mode") {
                state.toggleTriggerMode()
            }
            Button(state.useMockMode ? "Use Live Gemini (\(Config.geminiModel))" : "Use Offline Mock Mode") {
                state.toggleMockMode()
            }
            Divider()
            Button("Quit Decision Compiler") {
                NSApp.terminate(nil)
            }
        }
        .help("Click to open Decision Compiler (⌥Space) · Drag to move")
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct DockVisualEffectBlur: NSViewRepresentable {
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
