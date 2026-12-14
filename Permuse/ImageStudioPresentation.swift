import SwiftUI

// The cloth and print marks are drawn locally; only actual saved work appears in the gallery.
struct ImageStudioCloth: View {
    var body: some View {
        ZStack {
            Ink.canvas
            Canvas { context, size in
                var warp = Path(), weft = Path()
                for x in stride(from: CGFloat(0), to: size.width, by: 5) {
                    warp.move(to: CGPoint(x: x, y: 0)); warp.addLine(to: CGPoint(x: x, y: size.height))
                }
                for y in stride(from: CGFloat(0), to: size.height, by: 4) {
                    weft.move(to: CGPoint(x: 0, y: y)); weft.addLine(to: CGPoint(x: size.width, y: y))
                }
                context.stroke(warp, with: .color(.white.opacity(0.034)), lineWidth: 0.5)
                context.stroke(weft, with: .color(.black.opacity(0.15)), lineWidth: 0.65)
            }
        }.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// A small landscape print: offset plate, sun and three cut lines. Decorative, never a control.
struct ImageStudioPrintMark: View {
    var body: some View {
        Canvas { context, size in
            let unit = min(size.width / 84, size.height / 64)
            context.scaleBy(x: unit, y: unit)
            let back = CGRect(x: 12, y: 3, width: 67, height: 47)
            let front = CGRect(x: 4, y: 12, width: 67, height: 47)
            context.stroke(Path(back), with: .color(Ink.accent.opacity(0.55)), lineWidth: 1)
            context.fill(Path(front), with: .color(Ink.surface))
            context.stroke(Path(front), with: .color(Ink.accent), lineWidth: 1.4)
            context.clip(to: Path(front.insetBy(dx: 4, dy: 4)))
            context.fill(Path(ellipseIn: CGRect(x: 47, y: 19, width: 12, height: 12)), with: .color(Ink.accent))
            for offset in [CGFloat(0), 5, 10] {
                var ridge = Path()
                ridge.move(to: CGPoint(x: 0, y: 48 + offset))
                ridge.addQuadCurve(to: CGPoint(x: 40, y: 39 + offset), control: CGPoint(x: 20, y: 21 + offset))
                ridge.addQuadCurve(to: CGPoint(x: 74, y: 32 + offset), control: CGPoint(x: 55, y: 50 + offset))
                context.stroke(ridge, with: .color(Ink.accent), lineWidth: 1.4)
            }
        }.aspectRatio(84.0 / 64.0, contentMode: .fit).allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct ImageStudioOverline: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased()).font(.caption2.weight(.semibold)).tracking(1.4)
            .foregroundStyle(Ink.accent).fixedSize(horizontal: false, vertical: true)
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

struct ImageStudioMessage: View {
    let symbol: String
    let text: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: symbol).foregroundStyle(Ink.accent).accessibilityHidden(true)
            Text(verbatim: text).foregroundStyle(Ink.paper).fixedSize(horizontal: false, vertical: true)
        }.font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ImageStudioActionFace: View {
    let title: String
    let symbol: String
    var primary = false
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Label {
            Text(title).fixedSize(horizontal: false, vertical: true)
        } icon: { Image(systemName: symbol).accessibilityHidden(true) }
        .font(.headline).frame(maxWidth: .infinity).padding(.horizontal, 12).padding(.vertical, 10).frame(minHeight: 48)
        .foregroundStyle(primary && enabled ? Ink.canvas : (enabled ? Ink.accent : Ink.muted))
        .background(primary ? (enabled ? Ink.accent : Ink.raised) : Ink.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Ink.line).allowsHitTesting(false) }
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
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        layout {
            Text(title).foregroundStyle(Ink.muted)
            if !type.isAccessibilitySize { Spacer(minLength: 0) }
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(verbatim: value).foregroundStyle(Ink.paper).multilineTextAlignment(type.isAccessibilitySize ? .leading : .trailing)
                if disclosure { Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold)).foregroundStyle(Ink.accent).accessibilityHidden(true) }
            }
        }.font(.subheadline).fixedSize(horizontal: false, vertical: true).padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
}
