import SwiftUI

private struct MotionVisibleKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var motionSurfaceVisible: Bool {
        get { self[MotionVisibleKey.self] }
        set { self[MotionVisibleKey.self] = newValue }
    }
}

/// Keep time-driven rendering in the small decorative layers. The text editor,
/// transcript and navigation tree never observe a display timer.
struct MotionClock<Content: View>: View {
    var running: Bool
    var framesPerSecond: Double = 30
    @ViewBuilder var frame: (Double) -> Content
    @Environment(\.scenePhase) private var scene
    @Environment(\.motionSurfaceVisible) private var surfaceVisible
    @AppMotion private var motion
    @State private var visible = false
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    var body: some View {
        let play = running && visible && surfaceVisible && scene == .active && !motion.reduced && !lowPower
        Color.clear.overlay {
            if play {
                TimelineView(.animation(minimumInterval: 1 / framesPerSecond)) { tick in
                    frame(tick.date.timeIntervalSinceReferenceDate)
                }
            } else {
                // A still pose keeps the mark and activity cues visible.
                frame(0)
            }
        }
        .onAppear { lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled; visible = true }
        .onDisappear { visible = false }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Drive the seal, rim and two counter-rotating lights from one local clock.
/// Voice uses the same glass rim around its own status symbol.
struct LivingHalo: View {
    var active = true
    var engaged = false
    var tilt: Double = -12
    var markWidth: CGFloat?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    @AppMotion private var motion
    @State private var origin = Date.timeIntervalSinceReferenceDate
    @State private var lastTouch: TimeInterval?

    var body: some View {
        let ink = Ink.paper
        let glass = !solid && contrast != .increased
        MotionClock(running: active && (glass || markWidth != nil), framesPerSecond: 60) { time in
            let pose = EmblemPose(seconds: time - origin, engaged: engaged)
            let touch = lastTouch.map { time - $0 } ?? -1
            ZStack {
                if glass {
                    ZStack {
                        ink.mask { Image("Halo").resizable().scaledToFit().luminanceToAlpha() }
                            .opacity(scheme == .dark ? 0.95 : 0.58)
                        lights(pose, ink: ink, touch: touch)
                    }
                    .scaleEffect(x: pose.scale, y: 1 / pose.scale)
                    .rotationEffect(.degrees(tilt + pose.tilt))
                }
                if let width = markWidth {
                    let kick = (0...0.7).contains(touch) ? sin(.pi * touch / 0.7) : 0
                    Seal(size: width * 0.30, tint: scheme == .dark ? nil : ink)
                        .rotationEffect(.degrees(pose.rotation + 22 * kick))
                        .scaleEffect(pose.scale + 0.12 * kick)
                        .offset(y: width * pose.lift)
                }
            }
        }
        .background(Color.clear)
        .contentShape(Ellipse())
        .onTapGesture { if active && !motion.reduced { lastTouch = Date.timeIntervalSinceReferenceDate } }
        .accessibilityHidden(true)
    }

    private func lights(_ pose: EmblemPose, ink: Color, touch: Double) -> some View {
        Canvas { context, size in
            let w = size.width
            context.translateBy(x: w * 0.5, y: size.height * 0.5)
            orbit(&context, color: ink, radius: w * 0.39, angle: pose.orbit, width: 1.65)
            orbit(&context, color: ink.opacity(0.86), radius: w * 0.305,
                  angle: .pi - pose.orbit * 2, width: 1.05)
            for delay in [0.0, 0.18] {
                let progress = (touch - delay) / 0.95
                guard (0..<1).contains(progress) else { continue }
                let r = w * (0.22 + 0.25 * (1 - pow(1 - progress, 3)))
                let rect = CGRect(x: -r, y: -r * 0.58, width: 2 * r, height: 1.16 * r)
                context.stroke(Path(ellipseIn: rect), with: .color(ink.opacity(0.72 * (1 - progress))), lineWidth: 1.2)
            }
        }
    }

    private func orbit(_ context: inout GraphicsContext, color: Color, radius: CGFloat, angle: Double, width: CGFloat) {
        let rect = CGRect(x: -radius, y: -radius * 0.58, width: radius * 2, height: radius * 1.16)
        let head = CGPoint(x: radius * cos(angle), y: 0.58 * radius * sin(angle))
        let bearing = atan2(head.y, head.x)
        let trail = Gradient(stops: [
            .init(color: color, location: 0),
            .init(color: .clear, location: 0.055),
            .init(color: .clear, location: 0.69),
            .init(color: color.opacity(0.32), location: 0.9),
            .init(color: color, location: 1)
        ])
        context.stroke(Path(ellipseIn: rect), with: .conicGradient(trail, center: .zero, angle: .radians(bearing)), lineWidth: width)
        let glow = width * 6
        let box = CGRect(x: head.x - glow, y: head.y - glow, width: 2 * glow, height: 2 * glow)
        context.fill(Path(ellipseIn: box), with: .radialGradient(Gradient(colors: [color.opacity(0.78), .clear]),
                                                               center: head, startRadius: 0, endRadius: glow))
        let inset = glow - 1.55 * width
        context.fill(Path(ellipseIn: box.insetBy(dx: inset, dy: inset)), with: .color(color))
    }
}

struct ComposerLight: View {
    let focused: Bool
    let busy: Bool
    @AppMotion private var motion

    var body: some View {
        let outline = RoundedRectangle(cornerRadius: 28, style: .continuous)
        ZStack {
            outline.strokeBorder(Ink.paper.opacity(focused ? 0.22 : 0), lineWidth: 0.9)
                .animation(motion.feedback, value: focused)
            if busy {
                MotionClock(running: true) { time in
                    let turn = time.truncatingRemainder(dividingBy: 2.3) / 2.3
                    outline.strokeBorder(
                        AngularGradient(colors: [.clear, Ink.accent.opacity(0.16), Ink.accent, .clear,
                                                 .clear, Ink.accent.opacity(0.58), .clear],
                                        center: .center, angle: .degrees(360 * turn)), lineWidth: 1.7)
                        .opacity(time == 0 ? 0 : 1)
                }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Three lights follow a figure eight while the first token is pending.
/// Fade the tails toward the crossing, leaving the lead dots distinct.
struct ThinkingLights: View {
    var body: some View {
        let ink = Ink.accent
        MotionClock(running: true) { time in
            Canvas { context, size in
                context.translateBy(x: size.width / 2, y: size.height / 2)
                let phase = time.truncatingRemainder(dividingBy: 2.4) * .pi / 1.2
                for light in 0..<3 {
                    let lead = phase + Double(light) * 2 * .pi / 3
                    for step in (0...12).reversed() {
                        let angle = lead - Double(step) * 0.067
                        let strength = 1 - Double(step) / 13
                        let r = step == 0 ? 3.25 : 2.1 * strength
                        let dot = CGRect(x: 16 * sin(angle) - r, y: 7.5 * sin(2 * angle) - r,
                                         width: 2 * r, height: 2 * r)
                        context.fill(Path(ellipseIn: dot), with: .color(ink.opacity(strength * strength)))
                    }
                }
            }
        }.frame(width: 42, height: 26)
    }
}

/// A traveling wave replaces the thinking lights once text starts arriving.
struct ResponseWave: View {
    var body: some View {
        MotionClock(running: true) { time in
            HStack(spacing: 2.5) {
                ForEach(0..<7, id: \.self) { i in
                    let wave = 0.5 + 0.5 * sin(time * 6.4 - Double(i) * 0.92)
                    let taper = 1 - 0.14 * Double(abs(i - 3))
                    Capsule().frame(width: 2.5, height: 18)
                        .scaleEffect(x: 1, y: 0.18 + 0.82 * taper * wave)
                        .opacity(0.42 + 0.58 * wave)
                }
            }
        }.frame(width: 34, height: 20).foregroundStyle(Ink.accent)
    }
}

/// Only the just-submitted turn gets this entrance. The scroll anchor and
/// touch targets are laid out in their final positions from the first frame.
struct SentMessageArrival: ViewModifier {
    let active: Bool
    @State private var arrived = false
    @AppMotion private var motion

    func body(content: Content) -> some View {
        let launch = active && !arrived && !motion.reduced
        content
            .scaleEffect(launch ? 0.93 : 1, anchor: .bottomTrailing)
            .offset(y: launch ? 26 : 0)
            .opacity(launch ? 0.25 : 1)
            .onAppear {
                if launch { withAnimation(motion.arrival) { arrived = true } }
            }
    }
}

/// A brief echo of the circular Send button. The new Stop button is live
/// throughout and never moves with the ring.
struct SendPulse: View {
    @State private var expanded = false
    @AppMotion private var motion

    var body: some View {
        Circle().stroke(Ink.accent, lineWidth: 1.5)
            .frame(width: 38, height: 38)
            .scaleEffect(expanded ? 1.65 : 1)
            .opacity(expanded || motion.reduced ? 0 : 0.85)
            .onAppear { withAnimation(motion.reduced ? nil : .easeOut(duration: 0.46)) { expanded = true } }
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// One entrance per mounted item. Its hit area is always in the final layout.
private struct RevealItem: ViewModifier {
    let index: Int
    @AppMotion private var motion
    @State private var arrived = false

    func body(content: Content) -> some View {
        let settled = arrived || motion.reduced
        content
            .opacity(settled ? 1 : 0.4)
            .offset(y: settled ? 0 : 9)
            .onAppear {
                withAnimation(motion.arrival?.delay(0.042 * Double(min(index, 4)))) { arrived = true }
            }
    }
}

extension View {
    func revealItem(_ index: Int = 0) -> some View { modifier(RevealItem(index: index)) }
}
