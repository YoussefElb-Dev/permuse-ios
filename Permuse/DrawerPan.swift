import SwiftUI
import UIKit

/// Recognize only horizontal drawer pulls. Once one begins, cancel the tap on
/// the row under the finger; a simultaneous SwiftUI drag can activate that row.
@available(iOS 18, *)
struct DrawerPan: UIGestureRecognizerRepresentable {
    let accepts: (CGFloat, CGFloat, CGPoint) -> Bool
    let changed: (CGFloat) -> Void
    let ended: (CGFloat, CGFloat) -> Void
    let cancelled: () -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: DrawerPan
        let converter: CoordinateSpaceConverter

        init(parent: DrawerPan, converter: CoordinateSpaceConverter) {
            self.parent = parent
            self.converter = converter
        }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let pan = gesture as? UIPanGestureRecognizer else { return false }
            let delta = pan.translation(in: pan.view)
            let velocity = pan.velocity(in: pan.view)
            let start = CGPoint(x: converter.localLocation.x - delta.x, y: converter.localLocation.y - delta.y)
            return parent.accepts(velocity.x, velocity.y, start)
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            other.view is UIScrollView && other is UIPanGestureRecognizer
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator(parent: self, converter: converter)
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.cancelsTouchesInView = true
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        context.coordinator.parent = self
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let delta = pan.translation(in: pan.view).x
        switch pan.state {
        case .began, .changed: changed(delta)
        case .ended: ended(delta, delta + 0.15 * pan.velocity(in: pan.view).x)
        case .cancelled, .failed: cancelled()
        default: break
        }
    }
}
