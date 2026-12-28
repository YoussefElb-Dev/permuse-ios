import Foundation

/// Values shared by directly manipulated surfaces and the transitions that finish them.
struct FolioMotion: Equatable {
    let reduced: Bool
    var pressScale: CGFloat { reduced ? 1 : 0.978 }
    var arrivalDistance: CGFloat { reduced ? 0 : 5 }
    var selectionDuration: TimeInterval { reduced ? 0 : 0.22 }
    var drawerDuration: TimeInterval { reduced ? 0.12 : 0.30 }
    func drawerOffset(progress: CGFloat, width: CGFloat, leadingSign: CGFloat) -> CGFloat {
        guard !reduced, width.isFinite, progress.isFinite, width > 0 else { return 0 }
        return (leadingSign < 0 ? -1 : 1) * width * (min(1,max(0,progress)) - 1)
    }
    func drawerOpacity(progress: CGFloat) -> Double {
        reduced ? (progress.isFinite ? Double(min(1,max(0,progress))) : 0) : 1
    }
}

/// The mark has three arms. Ease through a third of a turn per beat, keeping
/// the speed continuous where three beats wrap back to the original pose.
struct EmblemPose {
    static let framesPerSecond = 60
    static let loopDuration: TimeInterval = 10.8
    let rotation: Double
    let scale: CGFloat
    let lift: CGFloat
    let tilt: Double
    let orbit: Double

    init(seconds: TimeInterval, engaged: Bool, subdued: Bool = false) {
        let t = seconds.isFinite ? max(0, seconds) : 0
        let beat = t.truncatingRemainder(dividingBy: Self.loopDuration) / 3.6
        let phase = beat * 2 * Double.pi
        rotation = 120 * beat - 14 * sin(phase)
        // Keep angular phase continuous when the editor takes focus.
        let excursion = subdued ? 0.4 : 1.0
        scale = 1 + 0.065 * excursion * sin(phase)
        lift = -0.019 * excursion * sin(phase)
        tilt = 5 * excursion * sin(2 * .pi * t / 5.4)
        let period = engaged ? 1.8 : 3.6
        orbit = 2 * .pi * t.truncatingRemainder(dividingBy: period) / period
    }
}
