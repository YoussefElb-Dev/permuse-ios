import Foundation

/// Distances are in points from the leading edge (positive = opening), even in RTL.
enum DrawerTravel {
    static func accepts(x: CGFloat, y: CGFloat, start: CGFloat, open: Bool) -> Bool {
        abs(x) >= 10 && abs(x) > abs(y) * 1.4 && (open ? x < 0 : (start <= 24 && x > 0))
    }

    static func fraction(open: Bool, delta: CGFloat, width: CGFloat) -> CGFloat {
        let origin: CGFloat = open ? 1 : 0
        guard width > 0 else { return origin }
        return min(1, max(0, origin + delta / width))
    }

    static func destination(open: Bool, delta: CGFloat, predicted: CGFloat, width: CGFloat) -> Bool {
        guard width > 0 else { return open }
        let direction: CGFloat = open ? -1 : 1
        let deliberateFlick = delta * direction >= 24 && predicted * direction > width * 0.52
        return delta * direction > width * 0.44 || deliberateFlick ? !open : open
    }
}
