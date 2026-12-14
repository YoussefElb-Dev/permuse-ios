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
        .font(.headline)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 14).padding(.vertical, 10).frame(minHeight: 48)
        .foregroundStyle(primary && enabled ? Ink.canvas : (enabled ? Ink.paper : Ink.muted))
        .background(primary ? (enabled ? Ink.paper : Ink.raised) : Ink.raised, in: Capsule())
        .overlay {
            if !primary || !enabled {
                Capsule().strokeBorder(Ink.line, lineWidth: 0.8).allowsHitTesting(false)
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
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        layout {
            Text(title).foregroundStyle(Ink.muted)
            if !type.isAccessibilitySize { Spacer(minLength: 0) }
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(verbatim: value).foregroundStyle(Ink.paper).multilineTextAlignment(type.isAccessibilitySize ? .leading : .trailing)
                if disclosure { Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold)).foregroundStyle(Ink.muted).accessibilityHidden(true) }
            }
        }.font(.subheadline).fixedSize(horizontal: false, vertical: true).padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
}
