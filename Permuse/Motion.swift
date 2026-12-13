import SwiftUI

/// Gesture, navigation, and feedback use separate timings. Never attach these to streamed text
/// or to the whole Studio: a token, keystroke, or disk write isn't a new visual state.
struct MotionProfile {
    let reduced: Bool
    var feedback: Animation { .easeOut(duration: reduced ? 0.10 : 0.16) }
    var settle: Animation { reduced ? feedback : .spring(duration: 0.34, bounce: 0) }
    var selection: Animation { reduced ? feedback : .smooth(duration: 0.23) }
    var appear: AnyTransition {
        reduced ? .opacity : .asymmetric(insertion: .offset(y: 8).combined(with: .opacity), removal: .opacity)
    }
    var screen: AnyTransition { reduced ? .opacity : .opacity.combined(with: .scale(scale: 0.985)) }
    var glyph: ContentTransition { reduced ? .opacity : .symbolEffect(.replace) }
    func panelX(_ fraction: CGFloat, width: CGFloat, sign: CGFloat) -> CGFloat {
        reduced ? 0 : sign * (fraction - 1) * width
    }
    func panelAlpha(_ fraction: CGFloat) -> Double { reduced ? Double(fraction) : 1 }
}

@propertyWrapper struct AppMotion: DynamicProperty {
    @Environment(\.accessibilityReduceMotion) private var reduced
    #if DEBUG
    private static let fixture = CommandLine.arguments.contains("-PermuseUITest") && CommandLine.arguments.contains("-ReduceMotionFixture")
    #endif
    var wrappedValue: MotionProfile {
        #if DEBUG
        return MotionProfile(reduced: reduced || Self.fixture)
        #else
        return MotionProfile(reduced: reduced)
        #endif
    }
}
