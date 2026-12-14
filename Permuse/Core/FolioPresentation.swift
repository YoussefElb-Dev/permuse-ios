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
