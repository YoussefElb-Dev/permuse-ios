import SwiftUI

/// Gesture, navigation, and feedback use separate timings. Never attach these to streamed text
/// or to the whole Studio: a token, keystroke, or disk write isn't a new visual state.
struct MotionProfile {
    let reduced: Bool
    var policy: FolioMotion { FolioMotion(reduced:reduced) }
    var feedback: Animation? { reduced ? nil : .easeOut(duration:0.16) }
    var settle: Animation { reduced ? .easeOut(duration:policy.drawerDuration) : .spring(duration:policy.drawerDuration,bounce:0) }
    var selection: Animation? { reduced ? nil : .smooth(duration:policy.selectionDuration) }
    var arrival: Animation? { reduced ? nil : .spring(duration: 0.36, bounce: 0.13) }
    var attachment: AnyTransition {
        reduced ? .opacity : .asymmetric(insertion: .scale(scale: 0.88, anchor: .bottom).combined(with: .opacity),
                                         removal: .scale(scale: 0.92).combined(with: .opacity))
    }
    var appear: AnyTransition {
        reduced ? .opacity : .asymmetric(insertion:.offset(y:policy.arrivalDistance).combined(with:.opacity),removal:.opacity)
    }
    // Keep the reading surface at full scale. Shrinking two pages of type at once blurs both.
    var screen: AnyTransition { .opacity }
    var glyph: ContentTransition { reduced ? .opacity : .symbolEffect(.replace) }
    func panelX(_ fraction: CGFloat, width: CGFloat, sign: CGFloat) -> CGFloat {
        policy.drawerOffset(progress:fraction,width:width,leadingSign:sign)
    }
    func panelAlpha(_ fraction: CGFloat) -> Double { policy.drawerOpacity(progress:fraction) }
}

@propertyWrapper struct AppMotion: DynamicProperty {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage("appearance.liveMotion") private var liveMotion = true
    #if DEBUG
    private static let fixture = CommandLine.arguments.contains("-PermuseUITest") && CommandLine.arguments.contains("-ReduceMotionFixture")
    #endif
    var wrappedValue: MotionProfile {
        #if DEBUG
        return MotionProfile(reduced: reduced || !liveMotion || Self.fixture)
        #else
        return MotionProfile(reduced: reduced || !liveMotion)
        #endif
    }
}
