import SwiftUI

enum CubeMotionMode: Equatable, Sendable {
    case idle
    case gentleBounce
    case excitedRoam
}

struct BouncingCubeView: View {
    let motionMode: CubeMotionMode
    let pulseToken: Int
    var cubeSize: CGFloat = 24
    var roamWidth: CGFloat = 0
    var isInteractive: Bool = true

    @State private var physics = CubePhysicsModel()

    init(
        motionMode: CubeMotionMode,
        pulseToken: Int,
        cubeSize: CGFloat = 24,
        roamWidth: CGFloat = 0,
        isInteractive: Bool = true
    ) {
        self.motionMode = motionMode
        self.pulseToken = pulseToken
        self.cubeSize = cubeSize
        self.roamWidth = roamWidth
        self.isInteractive = isInteractive
    }

    init(
        isBouncing: Bool,
        pulseToken: Int,
        cubeSize: CGFloat = 24,
        roamWidth: CGFloat = 0,
        isInteractive: Bool = true
    ) {
        self.motionMode = isBouncing ? .excitedRoam : .idle
        self.pulseToken = pulseToken
        self.cubeSize = cubeSize
        self.roamWidth = roamWidth
        self.isInteractive = isInteractive
    }

    var body: some View {
        let canvas = TimelineView(.animation) { context in
            Canvas { graphics, size in
                physics.step(
                    at: context.date,
                    motionMode: motionMode,
                    roamWidth: roamWidth,
                    cubeSize: cubeSize,
                    canvasSize: size
                )
                drawCubeScene(in: &graphics, size: size)
            }
        }

        Group {
            if isInteractive {
                canvas
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                physics.handleDragChanged(translation: value.translation)
                            }
                            .onEnded { value in
                                physics.handleDragEnded(
                                    translation: value.translation,
                                    predictedEndTranslation: value.predictedEndTranslation
                                )
                            }
                    )
                    .help("Drag to spin or click to boing!")
            } else {
                canvas
                    .allowsHitTesting(false)
            }
        }
        .onChange(of: pulseToken) { _, _ in
            physics.triggerPulse()
        }
        .onChange(of: motionMode) { _, newValue in
            if newValue == .excitedRoam {
                physics.kickOffBounce()
            }
        }
    }

    private func drawCubeScene(in graphics: inout GraphicsContext, size: CGSize) {
        let halfRoam = max(0, roamWidth / 2)
        let clampedOffsetX = max(-halfRoam, min(halfRoam, physics.offsetX))

        let baselineY = size.height * 0.5 + cubeSize * 0.42
        let centerX = size.width * 0.5 + clampedOffsetX
        let centerY = baselineY - physics.bounceHeight - cubeSize * 0.5

        // Ground shadow beneath the cube
        let heightRatio = max(0, min(1, physics.bounceHeight / max(1, cubeSize * 1.1)))
        let shadowScale = 1.0 - 0.45 * heightRatio
        let shadowAlpha = 0.24 * (1.0 - 0.55 * heightRatio)
        let shadowW = cubeSize * 0.92 * shadowScale
        let shadowH = max(3, cubeSize * 0.22 * shadowScale)
        let shadowRect = CGRect(
            x: centerX - shadowW / 2,
            y: baselineY + cubeSize * 0.16 - shadowH / 2,
            width: shadowW,
            height: shadowH
        )
        graphics.fill(
            Path(ellipseIn: shadowRect),
            with: .color(Color.black.opacity(shadowAlpha))
        )

        // Sparkles when bouncing or excited
        let now = Date.timeIntervalSinceReferenceDate
        let isExcited = motionMode == .excitedRoam || now < physics.excitedUntil
        if isExcited {
            drawSparkles(in: &graphics, center: CGPoint(x: centerX, y: centerY), cubeSize: cubeSize, time: now)
        }

        // Squash & stretch near impact
        let stretchY = physics.scaleY
        let stretchX = 1.0 / max(0.7, sqrt(stretchY))
        let half = cubeSize * 0.5

        let rawVertices: [Vec3] = [
            Vec3(-half * stretchX, -half * stretchY, -half * stretchX), // 0: back-top-left
            Vec3( half * stretchX, -half * stretchY, -half * stretchX), // 1: back-top-right
            Vec3( half * stretchX,  half * stretchY, -half * stretchX), // 2: back-bottom-right
            Vec3(-half * stretchX,  half * stretchY, -half * stretchX), // 3: back-bottom-left
            Vec3(-half * stretchX, -half * stretchY,  half * stretchX), // 4: front-top-left
            Vec3( half * stretchX, -half * stretchY,  half * stretchX), // 5: front-top-right
            Vec3( half * stretchX,  half * stretchY,  half * stretchX), // 6: front-bottom-right
            Vec3(-half * stretchX,  half * stretchY,  half * stretchX)  // 7: front-bottom-left
        ]

        let rot = Rotation3D(pitch: physics.pitch, yaw: physics.yaw, roll: physics.roll)
        let cameraDist = max(90.0, cubeSize * 4.4)
        let transformed = rawVertices.map { rot.apply($0) }
        let projected = transformed.map { project($0, center: CGPoint(x: centerX, y: centerY), cameraDist: cameraDist) }

        struct FaceSpec {
            let indices: [Int]
            let color: Color
            let isFront: Bool
        }

        // Winding order produces outward normals in our screen-Y-down, +Z-toward-viewer coordinate system.
        let faces: [FaceSpec] = [
            FaceSpec(indices: [4, 5, 6, 7], color: Color(red: 0.48, green: 0.78, blue: 1.00), isFront: true),  // Front (+Z) Sky Blue
            FaceSpec(indices: [1, 0, 3, 2], color: Color(red: 1.00, green: 0.67, blue: 0.80), isFront: false), // Back (-Z) Rose
            FaceSpec(indices: [0, 1, 5, 4], color: Color(red: 0.76, green: 0.68, blue: 1.00), isFront: false), // Top (-Y) Lavender
            FaceSpec(indices: [7, 6, 2, 3], color: Color(red: 1.00, green: 0.88, blue: 0.56), isFront: false), // Bottom (+Y) Butter
            FaceSpec(indices: [5, 1, 2, 6], color: Color(red: 0.53, green: 0.92, blue: 0.80), isFront: false), // Right (+X) Mint
            FaceSpec(indices: [0, 4, 7, 3], color: Color(red: 1.00, green: 0.78, blue: 0.60), isFront: false)  // Left (-X) Peach
        ]

        struct VisibleFace {
            let spec: FaceSpec
            let depth: Double
            let brightness: Double
            let points: [CGPoint]
        }

        let lightDir = Vec3(-0.35, -0.65, 0.75).normalized()
        var visibleFaces: [VisibleFace] = []

        for face in faces {
            let v0 = transformed[face.indices[0]]
            let v1 = transformed[face.indices[1]]
            let v2 = transformed[face.indices[2]]
            let normal = (v1 - v0).cross(v2 - v0).normalized()

            // Back-face cull in view space (+Z points toward viewer)
            guard normal.z > 0.02 else { continue }

            let avgZ = face.indices.reduce(0.0) { $0 + transformed[$1].z } / 4.0
            let diffuse = max(0.0, normal.dot(lightDir))
            let brightness = 0.78 + 0.28 * diffuse
            let pts = face.indices.map { projected[$0] }
            visibleFaces.append(VisibleFace(spec: face, depth: avgZ, brightness: brightness, points: pts))
        }

        visibleFaces.sort { $0.depth < $1.depth }

        for vf in visibleFaces {
            var path = Path()
            path.move(to: vf.points[0])
            for pt in vf.points.dropFirst() {
                path.addLine(to: pt)
            }
            path.closeSubpath()

            graphics.fill(path, with: .color(vf.spec.color.opacity(min(1.0, vf.brightness * 0.94))))

            // Soft specular sheen on top-left corner of visible faces
            graphics.stroke(
                path,
                with: .color(Color.white.opacity(0.62)),
                style: StrokeStyle(lineWidth: max(1.0, cubeSize * 0.048), lineCap: .round, lineJoin: .round)
            )

            if vf.spec.isFront {
                drawKawaiiFace(
                    in: &graphics,
                    rot: rot,
                    half: half,
                    stretchX: stretchX,
                    stretchY: stretchY,
                    center: CGPoint(x: centerX, y: centerY),
                    cameraDist: cameraDist,
                    cubeSize: cubeSize,
                    isExcited: isExcited,
                    time: now
                )
            }
        }
    }

    private func drawKawaiiFace(
        in graphics: inout GraphicsContext,
        rot: Rotation3D,
        half: Double,
        stretchX: Double,
        stretchY: Double,
        center: CGPoint,
        cameraDist: Double,
        cubeSize: CGFloat,
        isExcited: Bool,
        time: TimeInterval
    ) {
        func mapPoint(_ xFrac: Double, _ yFrac: Double) -> CGPoint {
            let v = Vec3(
                xFrac * half * stretchX,
                yFrac * half * stretchY,
                (half + 0.4) * stretchX
            )
            return project(rot.apply(v), center: center, cameraDist: cameraDist)
        }

        let ink = Color(red: 0.14, green: 0.18, blue: 0.28)
        let cheekColor = Color(red: 1.0, green: 0.48, blue: 0.64).opacity(0.75)

        // Rosy cheeks
        let cheekR = max(1.4, cubeSize * 0.085)
        for sx in [-0.46, 0.46] {
            let c = mapPoint(sx, 0.14)
            let rect = CGRect(x: c.x - cheekR, y: c.y - cheekR * 0.65, width: cheekR * 2, height: cheekR * 1.3)
            graphics.fill(Path(ellipseIn: rect), with: .color(cheekColor))
        }

        // Eyes (blink periodically when idle, happy ^ ^ when excited)
        let blinkCycle = time.truncatingRemainder(dividingBy: 3.8)
        let isBlinking = !isExcited && blinkCycle > 3.64

        if isExcited {
            for sx in [-0.30, 0.30] {
                let left = mapPoint(sx - 0.10, -0.05)
                let peak = mapPoint(sx, -0.18)
                let right = mapPoint(sx + 0.10, -0.05)
                var eye = Path()
                eye.move(to: left)
                eye.addQuadCurve(to: right, control: peak)
                graphics.stroke(
                    eye,
                    with: .color(ink),
                    style: StrokeStyle(lineWidth: max(1.3, cubeSize * 0.068), lineCap: .round)
                )
            }
        } else if isBlinking {
            for sx in [-0.30, 0.30] {
                let left = mapPoint(sx - 0.10, -0.08)
                let right = mapPoint(sx + 0.10, -0.08)
                var eye = Path()
                eye.move(to: left)
                eye.addLine(to: right)
                graphics.stroke(
                    eye,
                    with: .color(ink),
                    style: StrokeStyle(lineWidth: max(1.2, cubeSize * 0.06), lineCap: .round)
                )
            }
        } else {
            let eyeR = max(1.4, cubeSize * 0.082)
            for sx in [-0.30, 0.30] {
                let c = mapPoint(sx, -0.10)
                let rect = CGRect(x: c.x - eyeR, y: c.y - eyeR, width: eyeR * 2, height: eyeR * 2)
                graphics.fill(Path(ellipseIn: rect), with: .color(ink))

                let shineR = max(0.6, eyeR * 0.36)
                let shineRect = CGRect(
                    x: c.x - eyeR * 0.35 - shineR * 0.4,
                    y: c.y - eyeR * 0.35 - shineR * 0.4,
                    width: shineR * 2,
                    height: shineR * 2
                )
                graphics.fill(Path(ellipseIn: shineRect), with: .color(.white))
            }
        }

        // Mouth
        if isExcited {
            let left = mapPoint(-0.14, 0.14)
            let bottom = mapPoint(0.0, 0.34)
            let right = mapPoint(0.14, 0.14)
            var mouth = Path()
            mouth.move(to: left)
            mouth.addQuadCurve(to: right, control: bottom)
            mouth.closeSubpath()
            graphics.fill(mouth, with: .color(Color(red: 0.98, green: 0.38, blue: 0.52)))
            graphics.stroke(
                mouth,
                with: .color(ink),
                style: StrokeStyle(lineWidth: max(1.0, cubeSize * 0.045), lineCap: .round, lineJoin: .round)
            )
        } else {
            let left = mapPoint(-0.12, 0.15)
            let mid = mapPoint(0.0, 0.25)
            let right = mapPoint(0.12, 0.15)
            var mouth = Path()
            mouth.move(to: left)
            mouth.addQuadCurve(to: right, control: mid)
            graphics.stroke(
                mouth,
                with: .color(ink),
                style: StrokeStyle(lineWidth: max(1.1, cubeSize * 0.055), lineCap: .round)
            )
        }
    }

    private func drawSparkles(in graphics: inout GraphicsContext, center: CGPoint, cubeSize: CGFloat, time: TimeInterval) {
        let colors: [Color] = [
            Color(red: 1.0, green: 0.84, blue: 0.38),
            Color(red: 0.56, green: 0.85, blue: 1.0),
            Color(red: 1.0, green: 0.58, blue: 0.78)
        ]

        for i in 0..<3 {
            let angle = time * 3.4 + Double(i) * (2.0 * .pi / 3.0)
            let radius = Double(cubeSize) * (0.76 + 0.12 * sin(time * 5.0 + Double(i)))
            let sx = center.x + cos(angle) * radius
            let sy = center.y + sin(angle * 1.2) * radius * 0.55 - cubeSize * 0.1
            let starSize = max(2.2, cubeSize * 0.09)

            var star = Path()
            star.move(to: CGPoint(x: sx, y: sy - starSize))
            star.addLine(to: CGPoint(x: sx + starSize * 0.32, y: sy - starSize * 0.32))
            star.addLine(to: CGPoint(x: sx + starSize, y: sy))
            star.addLine(to: CGPoint(x: sx + starSize * 0.32, y: sy + starSize * 0.32))
            star.addLine(to: CGPoint(x: sx, y: sy + starSize))
            star.addLine(to: CGPoint(x: sx - starSize * 0.32, y: sy + starSize * 0.32))
            star.addLine(to: CGPoint(x: sx - starSize, y: sy))
            star.addLine(to: CGPoint(x: sx - starSize * 0.32, y: sy - starSize * 0.32))
            star.closeSubpath()

            graphics.fill(star, with: .color(colors[i].opacity(0.9)))
        }
    }

    private func project(_ v: Vec3, center: CGPoint, cameraDist: Double) -> CGPoint {
        let perspective = cameraDist / max(10.0, cameraDist - v.z)
        return CGPoint(
            x: center.x + v.x * perspective,
            y: center.y + v.y * perspective
        )
    }
}

// MARK: - Physics Model

@MainActor
private final class CubePhysicsModel {
    var pitch: Double = -0.22
    var yaw: Double = 0.36
    var roll: Double = 0.0

    var angularVelPitch: Double = 0.0
    var angularVelYaw: Double = 0.0

    var bounceHeight: Double = 0.0
    var velocityY: Double = 0.0
    var offsetX: Double = 0.0
    var velocityX: Double = 88.0
    var scaleY: Double = 1.0

    var excitedUntil: TimeInterval = 0
    private var lastUpdate: Date?
    private var isDragging = false
    private var dragStartPitch: Double = 0
    private var dragStartYaw: Double = 0

    func step(at date: Date, motionMode: CubeMotionMode, roamWidth: CGFloat, cubeSize: CGFloat, canvasSize: CGSize) {
        let dt: Double
        if let lastUpdate {
            dt = min(1.0 / 30.0, max(0.0, date.timeIntervalSince(lastUpdate)))
        } else {
            dt = 1.0 / 60.0
        }
        lastUpdate = date

        let t = date.timeIntervalSinceReferenceDate

        if !isDragging {
            switch motionMode {
            case .excitedRoam:
                // Active joyful tumbling + horizontal roaming + gravity bounce
                yaw += (2.4 + angularVelYaw) * dt
                pitch = -0.18 + sin(t * 4.5) * 0.24 + angularVelPitch * dt
                roll = sin(t * 3.8) * 0.16

                let gravity = Double(cubeSize) * 26.0
                let jumpSpeed = Double(cubeSize) * 7.8
                velocityY -= gravity * dt
                bounceHeight += velocityY * dt

                if bounceHeight <= 0 {
                    bounceHeight = 0
                    velocityY = jumpSpeed
                    scaleY = 0.78 // cute impact squash
                }

                let maxRoam = max(0.0, Double(roamWidth) * 0.5)
                if maxRoam > 1 {
                    offsetX += velocityX * dt
                    if offsetX > maxRoam {
                        offsetX = maxRoam
                        velocityX = -abs(velocityX)
                        angularVelYaw = -1.6
                    } else if offsetX < -maxRoam {
                        offsetX = -maxRoam
                        velocityX = abs(velocityX)
                        angularVelYaw = 1.6
                    }
                } else {
                    offsetX *= pow(0.05, dt)
                }

            case .gentleBounce:
                // Always-on cute vertical bounce in place with lively 3D tilt & squash
                offsetX *= pow(0.002, dt)

                let gravity = Double(cubeSize) * 19.0
                let hopSpeed = Double(cubeSize) * 4.6
                velocityY -= gravity * dt
                bounceHeight += velocityY * dt

                if bounceHeight <= 0 {
                    bounceHeight = 0
                    velocityY = hopSpeed
                    scaleY = 0.85
                }

                yaw += angularVelYaw * dt
                pitch += angularVelPitch * dt
                angularVelYaw *= pow(0.05, dt)
                angularVelPitch *= pow(0.05, dt)

                if abs(angularVelYaw) < 0.08 && abs(angularVelPitch) < 0.08 {
                    let targetYaw = 0.35 + sin(t * 1.9) * 0.32
                    let targetPitch = -0.22 + cos(t * 2.2) * 0.11
                    yaw += (targetYaw - normalizeAngle(yaw)) * min(1.0, dt * 4.2)
                    pitch += (targetPitch - normalizeAngle(pitch)) * min(1.0, dt * 4.2)
                    roll += (sin(t * 2.4) * 0.08 - roll) * min(1.0, dt * 4.5)
                }

            case .idle:
                // Settle horizontal roam back to center
                offsetX *= pow(0.002, dt)

                // Residual hop physics (from click or chip flip pulse)
                if bounceHeight > 0.01 || abs(velocityY) > 1.0 {
                    let gravity = Double(cubeSize) * 28.0
                    velocityY -= gravity * dt
                    bounceHeight += velocityY * dt
                    if bounceHeight <= 0 {
                        bounceHeight = 0
                        if abs(velocityY) > Double(cubeSize) * 2.2 {
                            velocityY = -velocityY * 0.42
                            scaleY = 0.80
                        } else {
                            velocityY = 0
                        }
                    }
                } else {
                    // Gentle idle hover
                    bounceHeight = max(0, sin(t * 2.6) * Double(cubeSize) * 0.08 + Double(cubeSize) * 0.08)
                }

                // Smoothly return toward friendly front-3/4 angle when not spun
                yaw += angularVelYaw * dt
                pitch += angularVelPitch * dt
                angularVelYaw *= pow(0.04, dt)
                angularVelPitch *= pow(0.04, dt)

                if abs(angularVelYaw) < 0.08 && abs(angularVelPitch) < 0.08 {
                    let targetYaw = 0.34 + sin(t * 1.4) * 0.16
                    let targetPitch = -0.20 + cos(t * 1.1) * 0.07
                    yaw += (targetYaw - normalizeAngle(yaw)) * min(1.0, dt * 3.5)
                    pitch += (targetPitch - normalizeAngle(pitch)) * min(1.0, dt * 3.5)
                    roll += (sin(t * 1.2) * 0.04 - roll) * min(1.0, dt * 4.0)
                }
            }
        }

        // Spring squash/stretch back toward 1.0
        scaleY += (1.0 - scaleY) * min(1.0, dt * 14.0)
    }

    func kickOffBounce() {
        excitedUntil = Date.timeIntervalSinceReferenceDate + 0.9
        if velocityY <= 0 {
            velocityY = 180
        }
        scaleY = 0.82
    }

    func triggerPulse() {
        excitedUntil = Date.timeIntervalSinceReferenceDate + 0.65
        velocityY = max(velocityY, 150)
        angularVelYaw += 4.2
        scaleY = 1.16
    }

    func handleDragChanged(translation: CGSize) {
        if !isDragging {
            isDragging = true
            dragStartPitch = pitch
            dragStartYaw = yaw
            angularVelPitch = 0
            angularVelYaw = 0
        }
        yaw = dragStartYaw + Double(translation.width) * 0.032
        pitch = dragStartPitch - Double(translation.height) * 0.032
        excitedUntil = Date.timeIntervalSinceReferenceDate + 0.5
    }

    func handleDragEnded(translation: CGSize, predictedEndTranslation: CGSize) {
        isDragging = false
        let dist = hypot(translation.width, translation.height)
        if dist < 5 {
            // Treat as a playful tap/boing!
            excitedUntil = Date.timeIntervalSinceReferenceDate + 0.9
            velocityY = 185
            angularVelYaw = 6.5
            angularVelPitch = 1.8
            scaleY = 0.78
        } else {
            let dx = predictedEndTranslation.width - translation.width
            let dy = predictedEndTranslation.height - translation.height
            angularVelYaw = max(-10, min(10, Double(dx) * 0.05))
            angularVelPitch = max(-8, min(8, -Double(dy) * 0.05))
            velocityY = max(velocityY, 95)
        }
    }

    private func normalizeAngle(_ angle: Double) -> Double {
        let twoPi = 2.0 * Double.pi
        var a = angle.truncatingRemainder(dividingBy: twoPi)
        if a > Double.pi { a -= twoPi }
        if a < -Double.pi { a += twoPi }
        return a
    }
}

// MARK: - 3D Math Helpers

private struct Vec3 {
    var x: Double
    var y: Double
    var z: Double

    init(_ x: Double, _ y: Double, _ z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }

    static func - (lhs: Vec3, rhs: Vec3) -> Vec3 {
        Vec3(lhs.x - rhs.x, lhs.y - rhs.y, lhs.z - rhs.z)
    }

    func dot(_ other: Vec3) -> Double {
        x * other.x + y * other.y + z * other.z
    }

    func cross(_ other: Vec3) -> Vec3 {
        Vec3(
            y * other.z - z * other.y,
            z * other.x - x * other.z,
            x * other.y - y * other.x
        )
    }

    func normalized() -> Vec3 {
        let len = sqrt(x * x + y * y + z * z)
        guard len > 1e-9 else { return Vec3(0, 0, 1) }
        return Vec3(x / len, y / len, z / len)
    }
}

private struct Rotation3D {
    let sp: Double, cp: Double
    let sy: Double, cy: Double
    let sr: Double, cr: Double

    init(pitch: Double, yaw: Double, roll: Double) {
        sp = sin(pitch); cp = cos(pitch)
        sy = sin(yaw); cy = cos(yaw)
        sr = sin(roll); cr = cos(roll)
    }

    func apply(_ v: Vec3) -> Vec3 {
        // Yaw (Y axis)
        let x1 = v.x * cy + v.z * sy
        let y1 = v.y
        let z1 = -v.x * sy + v.z * cy

        // Pitch (X axis)
        let x2 = x1
        let y2 = y1 * cp - z1 * sp
        let z2 = y1 * sp + z1 * cp

        // Roll (Z axis)
        let x3 = x2 * cr - y2 * sr
        let y3 = x2 * sr + y2 * cr
        let z3 = z2

        return Vec3(x3, y3, z3)
    }
}
