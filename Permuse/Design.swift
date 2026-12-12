import SwiftUI
import UIKit

enum Ink {
    static let canvas = Color(red:0.047,green:0.051,blue:0.055)
    static let surface = Color(red:0.092,green:0.098,blue:0.104)
    static let raised = Color(red:0.135,green:0.143,blue:0.149)
    static let line = Color(red:0.235,green:0.243,blue:0.249)
    static let paper = Color(red:0.959,green:0.949,blue:0.920)
    static let muted = Color(red:0.699,green:0.706,blue:0.690)
    static let accent = Color(red:0.905,green:0.825,blue:0.678)
}
struct InsetPanel: ViewModifier {
    @Environment(\.colorSchemeContrast) var contrast
    var fill: Color = Ink.surface; var radius: CGFloat = 18
    func body(content: Content) -> some View { content.background(fill,in:RoundedRectangle(cornerRadius:radius,style:.continuous)).overlay { RoundedRectangle(cornerRadius:radius,style:.continuous).strokeBorder(contrast == .increased ? Ink.muted : Ink.line,lineWidth:contrast == .increased ? 1.5 : 0.7) } }
}
extension View {
    func panel(_ fill: Color = Ink.surface, radius: CGFloat = 18) -> some View { modifier(InsetPanel(fill:fill,radius:radius)) }
    func canvas() -> some View { frame(maxWidth:.infinity,maxHeight:.infinity).background(Ink.canvas).foregroundStyle(Ink.paper) }
}
struct Press: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) var reduced
    func makeBody(configuration: Configuration) -> some View { configuration.label.contentShape(Rectangle()).opacity(configuration.isPressed ? 0.72 : 1).scaleEffect(configuration.isPressed && !reduced ? 0.98 : 1).animation(reduced ? nil : .easeOut(duration:0.14), value:configuration.isPressed) }
}
struct Kicker: View {
    let title: String
    init(_ title:String) { self.title = title }
    var body: some View { Text(title.uppercased()).font(.caption2.weight(.semibold)).tracking(1.5).foregroundStyle(Ink.muted) }
}
struct Seal: View {
    var size: CGFloat = 56
    var body: some View { Image("Seal").resizable().scaledToFit().frame(width:size,height:size).clipShape(RoundedRectangle(cornerRadius:size * 0.25,style:.continuous)).accessibilityHidden(true) }
}
struct ActionLabel: View {
    let title: String; var icon: String = "arrow.right"; var filled = false
    var body: some View {
        HStack { Text(title).font(.headline); Spacer(minLength:8); Image(systemName:icon).font(.body.weight(.semibold)) }
            .padding(.horizontal,16).padding(.vertical,8).frame(minHeight:48)
            .foregroundStyle(filled ? Ink.canvas : Ink.paper).background(filled ? Ink.accent : Ink.raised,in:RoundedRectangle(cornerRadius:14,style:.continuous))
    }
}
struct Intro: View {
    let index: String; let title: String; let detail: String
    var body: some View {
        VStack(alignment:.leading,spacing:9) { Kicker(index); Text(title).font(.system(.largeTitle,design:.serif)).accessibilityAddTraits(.isHeader); Text(detail).font(.subheadline).foregroundStyle(Ink.muted).fixedSize(horizontal:false,vertical:true) }.frame(maxWidth:.infinity,alignment:.leading)
    }
}
struct Waiting: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        HStack(spacing:9) {
            if reduced { Circle().fill(Ink.accent).frame(width:8,height:8) }
            else { TimelineView(.periodic(from:.now,by:0.1)) { timeline in
                let t = (sin(timeline.date.timeIntervalSinceReferenceDate * 2.6) + 1) / 2
                Circle().fill(Ink.accent).frame(width:8,height:8).shadow(color:Ink.accent.opacity(0.25 + t * 0.5),radius:2 + t * 4).opacity(0.6 + t * 0.4)
            }.accessibilityHidden(true) }
            Text("Waiting for reply…").font(.subheadline).foregroundStyle(Ink.muted)
        }.accessibilityElement(children:.combine).accessibilityLabel("Waiting for reply")
    }
}
struct CopyControl: View {
    var text: String; var label = "Copy"; @State private var copied = false; @State private var sequence = 0
    var body: some View {
        Button { UIPasteboard.general.setItems([["public.utf8-plain-text":text]],options:[.localOnly:true,.expirationDate:Date().addingTimeInterval(300)]); copied = true; sequence += 1 } label: {
            Label(copied ? "Copied" : label,systemImage:copied ? "checkmark" : "doc.on.doc").font(.caption.weight(.medium)).foregroundStyle(copied ? Ink.accent : Ink.muted).frame(minHeight:44)
        }.buttonStyle(Press()).sensoryFeedback(.success,trigger:sequence).task(id:sequence) { if copied { try? await Task.sleep(for:.seconds(2)); if !Task.isCancelled { copied = false } } }
    }
}
struct NoteBox: View {
    let icon: String; let text: String
    var body: some View { HStack(alignment:.firstTextBaseline,spacing:10) { Image(systemName:icon).foregroundStyle(Ink.accent).accessibilityHidden(true); Text(text).font(.footnote).foregroundStyle(Ink.muted).fixedSize(horizontal:false,vertical:true); Spacer(minLength:0) }.padding(13).panel(radius:12) }
}
