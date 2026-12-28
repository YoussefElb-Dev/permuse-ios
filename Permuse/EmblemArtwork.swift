import SwiftUI

/// The original seal has a bright bevel only a few pixels wide. Draw the
/// moving mark in view coordinates so no downsampled edge is rotated twice.
enum EmblemArtwork {
    private static let mark: Path = {
        var arm = Path()
        arm.move(to: CGPoint(x: 86, y: 39))
        arm.addLine(to: CGPoint(x: 101, y: 18))
        arm.addQuadCurve(to: CGPoint(x: 115, y: 16), control: CGPoint(x: 106, y: 10))
        arm.addLine(to: CGPoint(x: 256, y: 118))
        arm.addQuadCurve(to: CGPoint(x: 271, y: 110), control: CGPoint(x: 271, y: 129))
        arm.addLine(to: CGPoint(x: 270, y: 28))
        arm.addQuadCurve(to: CGPoint(x: 281, y: 17), control: CGPoint(x: 270, y: 17))
        arm.addLine(to: CGPoint(x: 307, y: 17))
        arm.addQuadCurve(to: CGPoint(x: 318, y: 28), control: CGPoint(x: 318, y: 17))
        arm.addLine(to: CGPoint(x: 319, y: 136))
        arm.addQuadCurve(to: CGPoint(x: 313, y: 147), control: CGPoint(x: 319, y: 143))
        arm.addLine(to: CGPoint(x: 264, y: 180))
        arm.addQuadCurve(to: CGPoint(x: 250, y: 180), control: CGPoint(x: 257, y: 185))
        arm.addLine(to: CGPoint(x: 88, y: 54))
        arm.addQuadCurve(to: CGPoint(x: 86, y: 39), control: CGPoint(x: 80, y: 48))
        arm.closeSubpath()
        var result = Path()
        for i in 0..<3 {
            let turn = CGAffineTransform(rotationAngle: CGFloat(i) * 2 * .pi / 3)
            result.addPath(arm, transform: turn.translatedBy(x: -200, y: -200))
        }
        return result
    }()

    static func drawMark(in context: GraphicsContext, width: CGFloat, pose: EmblemPose,
                         touch: Double, ink: Color, solid: Bool) {
        let kick = (0...0.7).contains(touch) ? sin(.pi * touch / 0.7) : 0
        let side = width * 0.30 * (pose.scale + 0.12 * kick)
        var seal = context
        seal.translateBy(x: 0, y: width * pose.lift)
        seal.rotate(by: .degrees(pose.rotation + 22 * kick))
        drawSeal(in: seal, side: side, ink: ink, solid: solid)
    }

    static func drawSeal(in context: GraphicsContext, side: CGFloat, ink: Color, solid: Bool) {
        var seal = context
        seal.scaleBy(x: side / 400, y: side / 400)
        let satin = Gradient(stops: [
            .init(color: ink, location: 0), .init(color: ink.opacity(0.9), location: 0.48),
            .init(color: ink, location: 1)
        ])
        seal.fill(mark, with: solid ? .color(ink) : .linearGradient(
            satin, startPoint: CGPoint(x: -200, y: -200), endPoint: CGPoint(x: 200, y: 200)))
    }

    static func drawRim(in context: GraphicsContext, width: CGFloat, pose: EmblemPose,
                        tilt: Double, touch: Double, ink: Color) {
        var rim = context
        rim.rotate(by: .degrees(tilt + pose.tilt))
        // A broad continuous highlight, with equal endpoints at the join.
        let sheen = Gradient(stops: [
            .init(color: ink.opacity(0.12), location: 0),
            .init(color: ink.opacity(0.18), location: 0.29),
            .init(color: ink.opacity(0.54), location: 0.43),
            .init(color: ink.opacity(0.94), location: 0.5),
            .init(color: ink.opacity(0.54), location: 0.57),
            .init(color: ink.opacity(0.18), location: 0.71),
            .init(color: ink.opacity(0.12), location: 1)
        ])
        func ellipse(_ radius: CGFloat) -> Path {
            Path(ellipseIn: CGRect(x: -radius, y: -0.61 * radius, width: 2 * radius, height: 1.22 * radius))
        }
        rim.stroke(ellipse(width * 0.405), with: .conicGradient(sheen, center: .zero, angle: .radians(pose.orbit - .pi)),
                   lineWidth: 1.35)
        rim.opacity = width < 156 ? 0.76 : 0.6
        rim.stroke(ellipse(width * 0.336), with: .conicGradient(sheen, center: .zero, angle: .radians(-pose.orbit)),
                   lineWidth: width < 156 ? 1.1 : 0.95)
        for delay in [0.0, 0.18] {
            let progress = (touch - delay) / 0.95
            guard (0..<1).contains(progress) else { continue }
            let radius = width * (0.22 + 0.25 * (1 - pow(1 - progress, 3)))
            rim.stroke(ellipse(radius), with: .color(ink.opacity(0.72 * (1 - progress))), lineWidth: 1.2)
        }
    }
}
