import SwiftUI
import QuartzCore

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
    var displayLinked = false
    @ViewBuilder var frame: (Double) -> Content
    @Environment(\.scenePhase) private var scene
    @Environment(\.motionSurfaceVisible) private var surfaceVisible
    @AppMotion private var motion
    @State private var visible = false
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    var body: some View {
        let play = running && visible && surfaceVisible && scene == .active && !motion.reduced && !lowPower
        Color.clear.overlay {
            if play && displayLinked {
                EmblemFrames(frame: frame)
            } else if play {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { tick in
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

/// The display link belongs only to the small, visible canvas. A binding
/// to its timestamp keeps ticks out of the editor and transcript view trees.
private struct EmblemFrames<Content: View>: View {
    let frame: (Double) -> Content
    @State private var timestamp = CACurrentMediaTime()
    @State private var link: CADisplayLink?

    private final class Target: NSObject {
        let timestamp: Binding<Double>
        init(_ timestamp: Binding<Double>) { self.timestamp = timestamp }
        @objc func tick(_ sender: CADisplayLink) {
            timestamp.wrappedValue = sender.targetTimestamp
        }
    }

    var body: some View {
        frame(timestamp)
            .onAppear {
                guard link == nil else { return }
                let driver = CADisplayLink(target: Target($timestamp), selector: #selector(Target.tick(_:)))
                let rate = Float(EmblemPose.framesPerSecond)
                driver.preferredFrameRateRange = CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
                driver.add(to: .main, forMode: .common)
                link = driver
            }
            .onDisappear { link?.invalidate(); link = nil }
    }
}

/// Voice uses the same vector rim around its own status symbol.
struct LivingHalo: View {
    var active = true
    var engaged = false
    var tilt: Double = -12
    var markWidth: CGFloat?
    var subdued = false
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    @AppMotion private var motion
    @State private var origin = CACurrentMediaTime()
    @State private var lastTouch: TimeInterval?

    var body: some View {
        let ink = Ink.paper
        let glass = !solid && contrast != .increased && WorkspaceAppearance.shared.glassStrength > 0
        let width = markWidth
        let angle = tilt
        MotionClock(running: active && (glass || width != nil), displayLinked: true) { time in
            let pose = EmblemPose(seconds: time - origin, engaged: engaged, subdued: subdued)
            let touch = lastTouch.map { time - $0 } ?? -1
            Canvas { context, size in
                context.translateBy(x: size.width / 2, y: size.height / 2)
                if glass {
                    EmblemArtwork.drawRim(in: context, width: size.width, pose: pose,
                                          tilt: angle, touch: touch, ink: ink)
                }
                if let width {
                    EmblemArtwork.drawMark(in: context, width: width, pose: pose,
                                           touch: touch, ink: ink, solid: !glass)
                }
            }
        }
        // MotionClock ignores touches. Give the ripple its own stable tap area.
        .background(Color.clear)
        .contentShape(Ellipse())
        .onTapGesture { if active && !motion.reduced { lastTouch = CACurrentMediaTime() } }
        .accessibilityHidden(true)
    }
}

struct ComposerLight: View {
    let focused: Bool
    let busy: Bool
    @AppMotion private var motion

    var body: some View {
        let outline = RoundedRectangle(cornerRadius: 28, style: .continuous)
        // The reply has its own progress indicator. Keep the field quiet.
        outline.strokeBorder(focused ? Ink.focusRing : (busy ? Ink.line : .clear),
                             lineWidth: focused ? 1.25 : 1)
            .animation(motion.feedback, value: focused)
            .animation(motion.feedback, value: busy)
            .allowsHitTesting(false).accessibilityHidden(true)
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
