import SwiftUI

/// Keep time-driven rendering in the small decorative layers. The text editor,
/// transcript and navigation tree never observe a display timer.
private struct MotionClock<Content: View>: View {
    var running: Bool
    @ViewBuilder var frame: (Double) -> Content
    @Environment(\.scenePhase) private var scene
    @AppMotion private var motion
    @State private var visible = false
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    var body: some View {
        let play = running && visible && scene == .active && !motion.reduced && !lowPower
        Color.clear.overlay {
            if play {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { tick in
                    frame(tick.date.timeIntervalSinceReferenceDate)
                }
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

/// Two specular highlights trace the tilted glass rim at different speeds.
/// The mark and the underlying artwork stay sharp and stationary.
struct LivingHalo: View {
    var active = true
    var engaged = false
    var tilt: Double = -12
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    @AppMotion private var motion
    @State private var lastTouch: TimeInterval?

    var body: some View {
        let ink = Ink.paper
        ZStack {
            if !solid && contrast != .increased {
                ink.mask { Image("Halo").resizable().scaledToFit().luminanceToAlpha() }
                    .opacity(scheme == .dark ? 0.88 : 0.52)
                MotionClock(running: active) { time in
                    Canvas { context, size in
                        let w = size.width
                        context.translateBy(x: w * 0.5, y: size.height * 0.5)
                        let speed = engaged ? 3.8 : 10.8
                        let phase = time.truncatingRemainder(dividingBy: speed) * 2 * .pi / speed
                        let breath = 0.5 + 0.5 * sin(time * 1.65)
                        let radius = w * (0.37 + 0.009 * breath)
                        stroke(&context, color: ink, radius: radius, angle: phase, width: 1.35)
                        stroke(&context, color: ink.opacity(0.76), radius: w * 0.30,
                               angle: .pi - phase * 2, width: 0.85)
                        if let start = lastTouch {
                            let progress = min(1, max(0, (time - start) / 1.05))
                            if progress < 1 {
                                let r = w * (0.23 + 0.25 * (1 - pow(1 - progress, 3)))
                                let rect = CGRect(x: -r, y: -r * 0.58, width: 2 * r, height: 1.16 * r)
                                context.stroke(Path(ellipseIn: rect), with: .color(ink.opacity(0.52 * (1 - progress))), lineWidth: 1)
                            }
                        }
                    }
                }
            }
        }
        .rotationEffect(.degrees(tilt))
        .contentShape(Ellipse())
        .onTapGesture { if active && !motion.reduced { lastTouch = Date.timeIntervalSinceReferenceDate } }
        .accessibilityHidden(true)
    }

    private func stroke(_ context: inout GraphicsContext, color: Color, radius: CGFloat, angle: Double, width: CGFloat) {
        let rect = CGRect(x: -radius, y: -radius * 0.58, width: radius * 2, height: radius * 1.16)
        let trail = Gradient(stops: [
            .init(color: color.opacity(0.96), location: 0),
            .init(color: color.opacity(0.38), location: 0.04),
            .init(color: .clear, location: 0.17),
            .init(color: .clear, location: 0.4),
            .init(color: color.opacity(0.42), location: 0.5),
            .init(color: .clear, location: 0.6),
            .init(color: .clear, location: 0.92),
            .init(color: color.opacity(0.96), location: 1)
        ])
        context.stroke(Path(ellipseIn: rect), with: .conicGradient(AnyGradient(trail), center: .zero, angle: .radians(angle)), lineWidth: width)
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
            MotionClock(running: busy) { time in
                let turn = time.truncatingRemainder(dividingBy: 3.2) / 3.2
                outline.strokeBorder(
                    AngularGradient(colors: [.clear, Ink.accent.opacity(0.13), Ink.accent.opacity(0.83), .clear,
                                             .clear, Ink.accent.opacity(0.38), .clear],
                                    center: .center, angle: .degrees(360 * turn)), lineWidth: 1.4)
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Used only while waiting for the provider. The static indicator remains
/// available when motion is disabled or the system enters Low Power Mode.
struct ResponseWave: View {
    var body: some View {
        ZStack {
            Image(systemName: "ellipsis").font(.system(size: 15, weight: .bold)).opacity(0.25)
            MotionClock(running: true) { time in
                HStack(spacing: 3) {
                    ForEach(0..<5, id: \.self) { i in
                        let amplitude = 0.5 + 0.5 * sin(time * 5.2 - Double(i) * 0.93)
                        Capsule().frame(width: 2.5, height: 16)
                            .scaleEffect(x: 1, y: 0.22 + 0.78 * amplitude)
                            .opacity(0.55 + 0.45 * amplitude)
                    }
                }
            }
        }.frame(width: 26, height: 20).foregroundStyle(Ink.accent)
            .accessibilityHidden(true)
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
