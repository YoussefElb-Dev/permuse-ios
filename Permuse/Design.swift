import SwiftUI
import UIKit

enum Ink {
    private static func swatch(_ rgb: Int) -> Color {
        Color(.sRGB, red:Double((rgb >> 16) & 255)/255, green:Double((rgb >> 8) & 255)/255, blue:Double(rgb & 255)/255, opacity:1)
    }
    static let canvas = swatch(0x171926)
    static let surface = swatch(0x212436)
    static let raised = swatch(0x30334A)
    static let paper = swatch(0xF6F3ED)
    static let muted = swatch(0xB8B8C9)
    static let accent = swatch(0xCAC0F5)
    static let line = muted.opacity(0.22)
}

/// Reserve glass for controls that float above the reading surface.
private struct FloatingSurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    var radius: CGFloat
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }
    @ViewBuilder func body(content: Content) -> some View {
        if opaque || contrast == .increased {
            content.background(Ink.raised, in: shape).overlay { shape.strokeBorder(contrast == .increased ? Ink.muted : Ink.line, lineWidth: 1).allowsHitTesting(false) }
        } else {
            #if compiler(>=6.2)
            if #available(iOS 26, *) {
                content.glassEffect(.regular, in: shape)
            } else { fallback(content) }
            #else
            fallback(content)
            #endif
        }
    }
    private func fallback(_ content: Content) -> some View {
        content.background { shape.fill(.regularMaterial).overlay { shape.fill(Ink.surface.opacity(0.66)) } }
            .overlay { shape.strokeBorder(Ink.line,lineWidth:0.8).allowsHitTesting(false) }
    }
}
extension View {
    func floating(_ radius: CGFloat = 30) -> some View { modifier(FloatingSurface(radius: radius)) }
}
struct InsetPanel: ViewModifier {
    @Environment(\.colorSchemeContrast) var contrast
    var fill: Color = Ink.surface; var radius: CGFloat = 18
    func body(content: Content) -> some View { content.background(fill,in:RoundedRectangle(cornerRadius:radius,style:.continuous)).overlay { RoundedRectangle(cornerRadius:radius,style:.continuous).strokeBorder(contrast == .increased ? Ink.muted : Ink.line,lineWidth:contrast == .increased ? 1.5 : 0.7).allowsHitTesting(false) } }
}
extension View {
    func panel(_ fill: Color = Ink.surface, radius: CGFloat = 18) -> some View { modifier(InsetPanel(fill:fill,radius:radius)) }
    func canvas() -> some View { frame(maxWidth:.infinity,maxHeight:.infinity).background(Ink.canvas).foregroundStyle(Ink.paper) }
    /// Style the scrolling surface only; keep native row semantics, picking and keyboard handling.
    func folioForm() -> some View {
        scrollContentBackground(.hidden).background(Ink.canvas).tint(Ink.accent)
            .environment(\.defaultMinListRowHeight,46)
            .toolbarBackground(Ink.canvas,for:.navigationBar)
    }
}
struct Press: ButtonStyle {
    @AppMotion private var motion
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(Rectangle()).opacity(enabled ? (configuration.isPressed ? 0.78 : 1) : 0.55)
            .scaleEffect(configuration.isPressed ? motion.policy.pressScale : 1)
            .animation(motion.reduced ? nil : .easeOut(duration:configuration.isPressed ? 0.085 : 0.16),value:configuration.isPressed)
    }
}
struct Kicker: View {
    let title: String
    init(_ title:String) { self.title = title }
    var body: some View { Text(title).font(.subheadline.weight(.medium)).foregroundStyle(Ink.muted) }
}
struct Seal: View {
    var size: CGFloat = 56
    var body: some View { Image("Seal").renderingMode(.template).resizable().scaledToFit().foregroundStyle(Ink.accent).frame(width:size,height:size).accessibilityHidden(true) }
}
struct ActionLabel: View {
    let title: String; var icon: String = "arrow.right"; var filled = false
    var body: some View {
        HStack { Text(title).font(.headline).multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:true); Spacer(minLength:8); Image(systemName:icon).font(.body.weight(.semibold)).accessibilityHidden(true) }
            .padding(.horizontal,16).padding(.vertical,8).frame(minHeight:48)
            .foregroundStyle(filled ? Ink.canvas : Ink.paper).background(filled ? Ink.accent : Ink.raised,in:RoundedRectangle(cornerRadius:14,style:.continuous))
    }
}
struct Intro: View {
    let index: String; let title: String; let detail: String
    var body: some View {
        VStack(alignment:.leading,spacing:9) { Text(title).font(.system(.largeTitle,design:.serif)).accessibilityAddTraits(.isHeader); Text(detail).font(.subheadline).foregroundStyle(Ink.muted).fixedSize(horizontal:false,vertical:true) }.frame(maxWidth:.infinity,alignment:.leading)
    }
}
struct Waiting: View {
    @AppMotion private var motion
    @Environment(\.scenePhase) private var phase
    var body: some View {
        HStack(spacing:9) {
            Group {
                if motion.reduced || phase != .active { Image(systemName:"ellipsis").foregroundStyle(Ink.accent) }
                else { ProgressView().controlSize(.small).tint(Ink.accent) }
            }.frame(width:20,height:20).accessibilityHidden(true)
            Text("Waiting for reply…").font(.subheadline).foregroundStyle(Ink.muted)
        }.accessibilityElement(children:.combine).accessibilityLabel("Waiting for reply")
    }
}
struct CopyControl: View {
    var text: String; var label = "Copy"; @State private var copied = false; @State private var sequence = 0; @AppMotion private var motion
    var body: some View {
        Button { UIPasteboard.general.setItems([["public.utf8-plain-text":text]],options:[.localOnly:true,.expirationDate:Date().addingTimeInterval(300)]); withAnimation(motion.feedback) { copied = true; sequence += 1 } } label: {
            Label(copied ? "Copied" : label,systemImage:copied ? "checkmark" : "doc.on.doc").font(.caption.weight(.medium)).foregroundStyle(copied ? Ink.accent : Ink.muted).frame(minHeight:44).contentTransition(motion.glyph)
        }.buttonStyle(Press()).sensoryFeedback(.success,trigger:sequence).task(id:sequence) { if copied { try? await Task.sleep(for:.seconds(2)); if !Task.isCancelled { copied = false } } }
    }
}
struct NoteBox: View {
    let icon: String; let text: String
    var body: some View { HStack(alignment:.firstTextBaseline,spacing:10) { Image(systemName:icon).foregroundStyle(Ink.accent).accessibilityHidden(true); Text(text).font(.footnote).foregroundStyle(Ink.muted).fixedSize(horizontal:false,vertical:true); Spacer(minLength:0) }.padding(.vertical,8) }
}
