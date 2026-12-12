import SwiftUI

struct ChatView: View {
    @EnvironmentObject var studio: Studio
    @Environment(\.accessibilityReduceMotion) var reduced
    @Environment(\.dynamicTypeSize) var type
    @FocusState private var composing: Bool
    @State private var routeSheet = false
    @State private var follow = true
    @State private var atEnd = true
    @State private var pulse = 0
    var body: some View {
        VStack(spacing:0) {
            if let thread = studio.thread { transcript(thread) } else { welcome }
        }.canvas().safeAreaInset(edge:.bottom,spacing:0) { composer }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement:.topBarLeading) { HStack(spacing:8) { Seal(size:29); Text("Permuse").font(.headline) }.accessibilityElement(children:.combine) }
            ToolbarItem(placement:.topBarTrailing) { Button { composing = false; studio.newChat(); follow = true } label: { Image(systemName:"square.and.pencil").frame(minWidth:44,minHeight:44) }.accessibilityLabel("New conversation").accessibilityIdentifier("newChat") }
        }.toolbarBackground(Ink.canvas,for:.navigationBar).toolbarBackground(.visible,for:.navigationBar)
        .sheet(isPresented:$routeSheet) { RouteSheet().environmentObject(studio).presentationDragIndicator(.visible) }
        .sensoryFeedback(.impact(weight:.light),trigger:pulse)
        .onChange(of:studio.library.lastThread) { _,_ in follow = true; atEnd = true }
    }
    private var welcome: some View {
        ScrollView { VStack(alignment:.leading,spacing:22) {
            VStack(alignment:.leading,spacing:14) {
                HStack { Kicker("01   /   Workspace"); Spacer(); Image(systemName:"circle.dotted").foregroundStyle(Ink.accent).accessibilityHidden(true) }
                Text("A place to think.").font(.system(.largeTitle,design:.serif)).accessibilityAddTraits(.isHeader)
                Text(studio.library.providers.isEmpty ? "Connect your own AI provider, then start with a question. Your conversations stay in this library." : "Start a conversation with the provider and model below.").font(.body).foregroundStyle(Ink.muted).fixedSize(horizontal:false,vertical:true)
            }
            if studio.library.providers.isEmpty {
                Button { studio.tab = .providers } label:{ ActionLabel(title:"Connect a provider",icon:"plus",filled:true) }.buttonStyle(Press()).accessibilityIdentifier("connectProvider")
            } else {
                VStack(alignment:.leading,spacing:6) { Kicker("Starting points"); suggestion("Untangle an idea", "Help me think through an idea. Ask one clarifying question to get started.", "scribble.variable"); suggestion("Make a plan", "Help me turn a goal into a practical plan. Start by asking me about the goal.", "list.bullet.indent") }
            }
        }.padding(.horizontal,22).padding(.vertical,24).frame(maxWidth:620) }.scrollDismissesKeyboard(.interactively)
    }
    private func suggestion(_ title:String,_ text:String,_ icon:String) -> some View {
        Button { studio.draft = text; composing = true; pulse += 1 } label: { HStack { Image(systemName:icon).foregroundStyle(Ink.accent).frame(width:24); Text(title).foregroundStyle(Ink.paper); Spacer(); Image(systemName:"arrow.up.left").foregroundStyle(Ink.muted) }.padding(.horizontal,13).frame(minHeight:46).panel(radius:12) }.buttonStyle(Press())
    }
    private func transcript(_ thread:ChatThread) -> some View {
        ScrollViewReader { proxy in
            ZStack(alignment:.bottomTrailing) {
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:24) {
                        Text(thread.title).font(.system(.title2,design:.serif)).accessibilityAddTraits(.isHeader)
                        ForEach(thread.messages) { entry in MessageRow(entry:entry,model:thread.route.model) }
                        Color.clear.frame(height:1).id("last").accessibilityHidden(true).onAppear { atEnd = true }.onDisappear { atEnd = false }
                    }.frame(maxWidth:640,alignment:.leading).padding(.horizontal,20).padding(.vertical,18)
                }.scrollDismissesKeyboard(.interactively)
                .simultaneousGesture(DragGesture(minimumDistance:18).onChanged { if $0.translation.height > 8 { follow = false } }.onEnded { if $0.translation.height < 0 && atEnd { follow = true } })
                .onAppear { proxy.scrollTo("last",anchor:.bottom) }
                .onChange(of:thread.id) { _,_ in proxy.scrollTo("last",anchor:.bottom) }
                .onChange(of:thread.messages.last?.text.count) { _,_ in if follow { proxy.scrollTo("last",anchor:.bottom) } }
                .onChange(of:thread.messages.count) { _,_ in follow = true; proxy.scrollTo("last",anchor:.bottom) }
                if !follow && !atEnd { Button { follow = true; withAnimation(reduced ? nil : .easeOut(duration:0.18)) { proxy.scrollTo("last",anchor:.bottom) } } label: { Image(systemName:"arrow.down").frame(width:44,height:44).panel(radius:22) }.padding(10).accessibilityLabel("Jump to latest message") }
            }
        }
    }
    private var routeTitle: String {
        if let t = studio.thread { return "\(studio.routeProvider?.name ?? t.route.providerName) · \(t.route.model)" }
        if let p = studio.routeProvider { return "\(p.name) · \(p.selected ?? "Choose model")" }; return "Choose a provider"
    }
    private var composer: some View {
        VStack(alignment:.leading,spacing:0) {
            Divider()
            VStack(alignment:.leading,spacing:0) {
                Button { composing = false; if studio.thread == nil && studio.library.providers.isEmpty { studio.tab = .providers } else { routeSheet = true } } label: {
                    HStack(spacing:7) { Image(systemName:studio.thread == nil ? "point.3.connected.trianglepath.dotted" : "pin"); Text(routeTitle).font(.caption.weight(.medium)).lineLimit(type.isAccessibilitySize ? nil : 2).multilineTextAlignment(.leading); Image(systemName:"chevron.down").font(.caption2); Spacer(minLength:0) }.foregroundStyle(Ink.muted).frame(minHeight:44)
                }.buttonStyle(Press()).accessibilityLabel("Provider and model, \(routeTitle)").accessibilityIdentifier("route")
                if studio.thread != nil && studio.routeProvider == nil { Text("Provider removed. Start a new conversation to use another provider.").font(.footnote).foregroundStyle(Ink.accent).padding(.bottom,6) }
                HStack(alignment:.bottom,spacing:8) {
                    TextField("Message…",text:$studio.draft,axis:.vertical).lineLimit(1...6).textFieldStyle(.plain).font(.body).focused($composing).accessibilityLabel("Message").accessibilityIdentifier("composer").padding(.vertical,12).padding(.leading,14)
                    if studio.busyHere {
                        Button { studio.stop(); pulse += 1 } label: { Image(systemName:"stop.fill").frame(width:44,height:44).foregroundStyle(Ink.canvas).background(Ink.accent,in:Circle()) }.buttonStyle(Press()).accessibilityLabel("Stop response").accessibilityIdentifier("stop")
                    } else {
                        Button { composing = false; follow = true; studio.send(); pulse += 1 } label: { Image(systemName:"arrow.up").font(.body.weight(.bold)).frame(width:44,height:44).foregroundStyle(studio.canSend ? Ink.canvas : Ink.muted).background(studio.canSend ? Ink.accent : Ink.raised,in:Circle()) }.buttonStyle(Press()).disabled(!studio.canSend).accessibilityLabel("Send message").accessibilityIdentifier("send")
                    }
                }.padding(4).panel(radius:25)
                if let id = studio.working, !studio.busyHere { Button("View active reply") { studio.open(id) }.font(.caption).frame(minHeight:44) }
            }.frame(maxWidth:640).padding(.horizontal,16).padding(.bottom,8)
        }.frame(maxWidth:.infinity).background(Ink.canvas)
    }
}
struct MessageRow: View {
    var entry: Entry; var model: String
    var body: some View {
        if entry.role == .user {
            HStack { Spacer(minLength:20); VStack(alignment:.leading,spacing:7) { Kicker("You"); Text(verbatim:entry.text).font(.body).textSelection(.enabled) }.padding(14).panel(Ink.raised,radius:17) }
        } else {
            VStack(alignment:.leading,spacing:9) {
                HStack(spacing:8) { Seal(size:23); Text(model).font(.caption.weight(.semibold)).foregroundStyle(Ink.muted).lineLimit(2) }.accessibilityElement(children:.combine).accessibilityLabel("Assistant, \(model)")
                if entry.state == .writing && entry.text.isEmpty { Waiting() }
                else if !entry.text.isEmpty {
                    if entry.state == .writing { Text(verbatim:entry.text).font(.body).lineSpacing(4).textSelection(.enabled) } else { AnswerView(text:entry.text) }
                }
                if let note = entry.note { Label(note,systemImage:entry.state == .stopped ? "stop.circle" : "exclamationmark.circle").font(.footnote).foregroundStyle(Ink.accent) }
                if !entry.text.isEmpty && entry.state != .writing { CopyControl(text:entry.text,label:"Copy reply") }
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
    }
}
struct RouteSheet: View {
    @EnvironmentObject var studio:Studio; @Environment(\.dismiss) var dismiss
    var body: some View {
        NavigationStack {
            Group {
                if let t = studio.thread {
                    ScrollView { VStack(alignment:.leading,spacing:18) { Kicker("Pinned to this thread"); Text(t.route.model).font(.title2).textSelection(.enabled); Text(studio.routeProvider?.name ?? t.route.providerName); if let p = studio.routeProvider { Text(p.base).font(.system(.footnote,design:.monospaced)).foregroundStyle(Ink.muted) }; NoteBox(icon:"pin",text:"Every message in this conversation goes to the same provider and model. Start a new conversation to change them."); Button { studio.newChat(); dismiss() } label:{ ActionLabel(title:"Start new conversation",icon:"square.and.pencil",filled:true) }.buttonStyle(Press()) }.padding(20) }
                } else { ModelList(fixed:nil) { dismiss() } }
            }.canvas().navigationTitle("Conversation route").navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement:.confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
