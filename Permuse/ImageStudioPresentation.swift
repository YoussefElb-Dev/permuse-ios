import SwiftUI

struct ImageStudioOverline: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.subheadline.weight(.medium)).foregroundStyle(Ink.muted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct ImageStudioWorkingMark: View {
    @AppMotion private var motion
    @Environment(\.scenePhase) private var phase
    var body: some View {
        Group {
            if motion.reduced || phase != .active { Image(systemName: "hourglass") }
            else { ProgressView().controlSize(.small) }
        }.foregroundStyle(Ink.accent).tint(Ink.accent).accessibilityHidden(true)
    }
}

/// A small landscape in motion, independent of the provider's output and elapsed time.
struct ImageStudioDevelopingPrint: View {
    let editing: Bool

    var body: some View {
        let frame = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let paper = Ink.paper
        let accent = Ink.accent
        return MotionClock(running: true) { time in
            Canvas { context, size in
                let phase = time.truncatingRemainder(dividingBy: 6) * .pi / 3
                let moon = CGPoint(x: 51 + 7 * cos(phase), y: 17 - 5 * sin(phase))
                let bounds = Path(CGRect(origin: .zero, size: size))
                let glow = Gradient(colors: [accent.opacity(0.38), .clear])
                context.fill(bounds, with: .radialGradient(glow, center: moon, startRadius: 4, endRadius: 29))
                context.fill(Path(ellipseIn: CGRect(x: moon.x - 6, y: moon.y - 6, width: 12, height: 12)),
                             with: .color(paper))
                glint(&context, at: CGPoint(x: 15, y: 17), radius: 3.5 + 2 * sin(phase * 3), color: accent)
                glint(&context, at: CGPoint(x: 28, y: 10), radius: 2.5 + 1.5 * cos(phase * 3), color: paper)
                ridge(&context, height: 33, drift: 13 * sin(phase), rise: 31, color: accent)
                ridge(&context, height: 40, drift: 14 * cos(phase), rise: -27, color: paper)

                // The light travels across the print, never acting as a progress estimate.
                let turn = time.truncatingRemainder(dividingBy: 2.4) / 2.4
                let x = (editing ? 1 - turn : turn) * 132 - 28
                let beam = Gradient(colors: [.clear, paper.opacity(0.13), paper.opacity(0.52), .clear])
                context.fill(bounds, with: .linearGradient(beam, startPoint: CGPoint(x: x - 18, y: 22),
                                                           endPoint: CGPoint(x: x + 6, y: 29)))
            }
        }
        .frame(width: 76, height: 52)
        .background(Ink.canvas)
        .clipShape(frame)
        .overlay { frame.strokeBorder(paper.opacity(0.22), lineWidth: 0.8) }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func ridge(_ context: inout GraphicsContext, height: CGFloat, drift: CGFloat, rise: CGFloat, color: Color) {
        var path = Path()
        path.move(to: CGPoint(x: -2, y: height))
        path.addCurve(to: CGPoint(x: 78, y: height - 3),
                      control1: CGPoint(x: 18 + drift, y: height - rise),
                      control2: CGPoint(x: 49 + drift, y: height + rise * 0.65))
        context.stroke(path, with: .color(color.opacity(0.85)), lineWidth: 1)
        path.addLine(to: CGPoint(x: 78, y: 52))
        path.addLine(to: CGPoint(x: -2, y: 52))
        path.closeSubpath()
        let wash = Gradient(colors: [color.opacity(0.62), color.opacity(0.08)])
        context.fill(path, with: .linearGradient(wash, startPoint: CGPoint(x: 0, y: height - 8),
                                                 endPoint: CGPoint(x: 0, y: 52)))
    }

    private func glint(_ context: inout GraphicsContext, at point: CGPoint, radius: CGFloat, color: Color) {
        var star = Path()
        let top = CGPoint(x: point.x, y: point.y - radius)
        star.move(to: top)
        star.addQuadCurve(to: CGPoint(x: point.x + radius, y: point.y), control: point)
        star.addQuadCurve(to: CGPoint(x: point.x, y: point.y + radius), control: point)
        star.addQuadCurve(to: CGPoint(x: point.x - radius, y: point.y), control: point)
        star.addQuadCurve(to: top, control: point)
        context.fill(star, with: .color(color))
    }
}

struct ImageStudioMessage: View {
    let symbol: String
    let text: String
    var tint: Color = Ink.accent
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Image(systemName: symbol).foregroundStyle(tint).accessibilityHidden(true)
            Text(verbatim: text).foregroundStyle(Ink.paper).fixedSize(horizontal: false, vertical: true)
        }.font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ImageStudioActionFace: View {
    let title: String
    let symbol: String
    var primary = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: type.isAccessibilitySize ? 16 : 24, style: .continuous)
        HStack(spacing: Space.sm) {
            if !type.isAccessibilitySize { Image(systemName: symbol).accessibilityHidden(true) }
            Text(title).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.center)
        }
        .font(.headline)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Space.md).padding(.vertical, Space.sm).frame(minHeight: 48)
        .foregroundStyle(primary && enabled ? Ink.canvas : (enabled ? Ink.paper : Ink.muted))
        .background(primary && enabled ? Ink.paper : Ink.raised, in: shape)
        .overlay {
            if !primary || !enabled {
                shape.strokeBorder(Ink.line, lineWidth: 0.8).allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
    }
}

/// Stack label and value at accessibility sizes, including inside configuration menus.
struct ImageStudioFact: View {
    let title: String
    let value: String
    var disclosure = false
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.xs)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.md))
        layout {
            Text(title).foregroundStyle(Ink.muted)
            if !type.isAccessibilitySize { Spacer(minLength: 0) }
            HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                Text(verbatim: value).foregroundStyle(Ink.paper).multilineTextAlignment(type.isAccessibilitySize ? .leading : .trailing)
                if disclosure { Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold)).foregroundStyle(Ink.muted).accessibilityHidden(true) }
            }
        }.font(.subheadline).fixedSize(horizontal: false, vertical: true).padding(.vertical, Space.xs)
        .frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
}
