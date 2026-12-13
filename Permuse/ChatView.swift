import SwiftUI

struct ChatView: View {
    var drawerObscuresChat = false
    let showDrawer: () -> Void
    @EnvironmentObject var studio: Studio
    @Environment(\.accessibilityReduceMotion) var reduced
    @Environment(\.dynamicTypeSize) var type
    @AppMotion private var motion
    @FocusState private var composing: Bool
    @State private var toolsSheet = false
    @State private var branching: Entry?
    @State private var jumpTo: UUID?
    @State private var highlighted: UUID?
    @State private var routeSheet = false
    @State private var effortSheet = false
    @State private var follow = true
    @State private var atEnd = true
    @State private var pulse = 0
    @StateObject private var reader = ReplyReader()
    @Environment(\.scenePhase) private var scenePhase
    var body: some View {
        VStack(spacing:0) {
            HStack {
                if drawerObscuresChat { sidebarGlyph.accessibilityHidden(true) }
                else {
                    Button { composing = false; showDrawer() } label: { sidebarGlyph }
                        .accessibilityLabel("Open sidebar").accessibilityIdentifier("sidebar")
                }
                Spacer()
                if studio.routeProvider != nil, studio.routeModel != nil {
                    effortButton
                    Spacer()
                }
                Button { composing = false; reader.stop(); studio.assistantSheet = .voice } label: { Image(systemName:"waveform").frame(width:44,height:44).floating() }
                    .accessibilityLabel("Voice conversation").accessibilityIdentifier("open-voice")
                Button { composing = false; withAnimation(motion.selection) { studio.newChat(); follow = true } } label: { Image(systemName: "square.and.pencil").frame(width: 44, height: 44).floating() }
                    .accessibilityLabel("New conversation").accessibilityIdentifier("newChat")
            }.buttonStyle(Press()).foregroundStyle(Ink.paper).padding(.horizontal, 14)
            ZStack {
                if let thread = studio.thread { transcript(thread).id(thread.id).transition(motion.screen) }
                else { welcome.transition(motion.screen) }
            }.frame(maxWidth:.infinity,maxHeight:.infinity).animation(motion.selection,value:studio.library.lastThread)
            composer
        }.canvas()
        .sheet(isPresented:$toolsSheet,onDismiss:{
            if let item = studio.pendingToolFromChat { studio.pendingToolFromChat = nil; studio.showAssistant(item) }
        }) { ConversationTools { target in jumpTo = target }.environmentObject(studio).presentationDragIndicator(.visible) }
        .sheet(item:$branching) { BranchPicker(entry:$0).environmentObject(studio).presentationDragIndicator(.visible) }
        .sheet(isPresented:$routeSheet) { RouteSheet().environmentObject(studio).presentationDragIndicator(.visible) }
        .sensoryFeedback(.impact(weight:.light),trigger:pulse)
        .onChange(of:studio.library.lastThread) { _,_ in reader.stop(); follow = true; atEnd = true }
        .onChange(of:scenePhase) { _,phase in if phase != .active {reader.stop()} }
        .onDisappear {reader.stop()}
    }
    private var sidebarGlyph: some View {
        Image(systemName: "sidebar.left").frame(width: 44, height: 44).floating().contentTransition(motion.glyph)
    }
    private var effortButton: some View {
        let selected = studio.reasoningEffort?.title ?? "Auto"
        return Button {
            composing = false; effortSheet = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "slider.horizontal.3")
                Text("Effort: \(selected)").lineLimit(2)
                Image(systemName: "chevron.down").font(.caption2)
            }.font(.subheadline.weight(.medium)).padding(.horizontal, 12).padding(.vertical, 6)
                .background(Ink.raised, in: Capsule()).frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("Reasoning effort").accessibilityValue(selected)
        .accessibilityIdentifier("reasoning-effort").disabled(studio.locked)
        .confirmationDialog("Reasoning effort", isPresented: $effortSheet, titleVisibility: .visible) {
            Button("Auto") { studio.setEffort(nil) }
            ForEach(ReasoningEffort.allCases, id: \.self) { level in
                Button(level.title) { studio.setEffort(level) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Choose how much reasoning to request for the next message. Not all models support explicit levels. Auto uses the provider’s default.")
        }
    }
    private var welcome: some View {
        ViewThatFits(in: .vertical) {
            greeting
            ScrollView { greeting }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private var greeting: some View {
        VStack(spacing: 22) {
            Seal(size: 40)
            Text("What’s on your mind?").font(.system(.largeTitle, design: .serif)).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
            routeButton
            if !studio.ephemeral { ViewThatFits(in:.horizontal) {
                HStack(spacing:8) { starter(.images); starter(.skills) }
                VStack(spacing:4) { starter(.images); starter(.skills) }
            } }
        }.padding(20)
    }
    private func starter(_ item: AssistantDestination) -> some View {
        Button { composing = false; studio.showAssistant(item) } label: {
            Label(item == .images ? "Create image" : "Use a skill", systemImage:item.icon)
                .font(.subheadline).padding(.horizontal,14).frame(minHeight:44).panel(radius:22)
        }.buttonStyle(Press()).accessibilityIdentifier("starter-" + item.rawValue)
    }
    private func transcript(_ thread:ChatThread) -> some View {
        ScrollViewReader { proxy in
            ZStack(alignment:.bottomTrailing) {
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:24) {
                        Text(thread.title).font(.system(.title2,design:.serif)).accessibilityAddTraits(.isHeader)
                        ForEach(thread.messages) { entry in
                            MessageRow(entry:entry,model:ModelName.display(entry.model ?? thread.route.model)).equatable()
                                .padding(.vertical,2).background(highlighted == entry.id ? Ink.accent.opacity(0.13) : .clear,in:RoundedRectangle(cornerRadius:12))
                                .contextMenu { if entry.role == .assistant && entry.state != .writing && !entry.text.isEmpty {Button("Read aloud"){reader.read(entry)}}; if entry.role == .user { Button("Edit and resend") { studio.editPrompt(entry) } }; Button("Bookmark message") { studio.bookmark(entry,text:entry.text) }; Button { branching = entry } label: { Label("Branch from here",systemImage:"arrow.triangle.branch") }.disabled(entry.state == .writing) }
                                .accessibilityAction(named:"Branch from here") { if entry.state != .writing { branching = entry } }
                                .id(entry.id).transition(motion.appear)
                        }
                        Color.clear.frame(height:1).id("last").accessibilityHidden(true).onAppear { atEnd = true }.onDisappear { atEnd = false }
                    }.frame(maxWidth:640,alignment:.leading).padding(.horizontal,20).padding(.vertical,18).animation(motion.selection,value:thread.messages.count)
                }.scrollDismissesKeyboard(.interactively)
                .simultaneousGesture(DragGesture(minimumDistance:18).onChanged { if $0.translation.height > 8 { follow = false } }.onEnded { if $0.translation.height < 0 && atEnd { follow = true } })
                .onAppear { if let dest = studio.focusEntry { proxy.scrollTo(dest,anchor:.center); highlighted = dest; follow = false; studio.focusEntry = nil } else { proxy.scrollTo("last",anchor:.bottom) } }
                .onChange(of:studio.focusEntry) { _,dest in if let dest { jumpTo = dest; studio.focusEntry = nil } }
                .onChange(of:thread.id) { _,_ in withAnimation(motion.selection) { proxy.scrollTo("last",anchor:.bottom) } }
                .onChange(of:jumpTo) { _,target in if let target { follow = false; withAnimation(motion.selection) { proxy.scrollTo(target,anchor:.center); highlighted = target }; jumpTo = nil } }
                .task(id:highlighted) { guard highlighted != nil else { return }; try? await Task.sleep(for:.seconds(2)); if !Task.isCancelled { withAnimation(motion.feedback) { highlighted = nil } } }
                .onChange(of:thread.messages.last?.text.utf8.count) { _,_ in if follow { proxy.scrollTo("last",anchor:.bottom) } }
                .onChange(of:thread.messages.count) { _,_ in follow = true; withAnimation(motion.selection) { proxy.scrollTo("last",anchor:.bottom) } }
                if !follow && !atEnd { Button { follow = true; withAnimation(motion.feedback) { proxy.scrollTo("last",anchor:.bottom) } } label: { Image(systemName:"arrow.down").frame(width:44,height:44).panel(radius:22) }.padding(10).accessibilityLabel("Jump to latest message") }
            }
        }
    }
    private var routeTitle: String {
        if let t = studio.thread { return "\(studio.routeProvider?.name ?? t.route.providerName) · \(ModelName.display(t.route.model))" }
        if let p = studio.routeProvider { return "\(p.name) · \(p.selected.map(ModelName.display) ?? "Choose model")" }; return "Choose a provider"
    }
    private var routeButton: some View {
        let empty = studio.thread == nil && studio.library.providers.isEmpty
        return Button {
            composing = false
            withAnimation(motion.selection) { if empty { studio.tab = .providers } else { routeSheet = true } }
        } label: {
            HStack(spacing: 7) {
                if empty { Image(systemName: "plus") }
                Text(empty ? "Connect a provider" : routeTitle).lineLimit(2)
                if !empty { Image(systemName: "chevron.down").font(.caption2) }
            }.font(.subheadline.weight(.medium)).padding(.horizontal, 16).padding(.vertical, 8).contentTransition(motion.glyph)
                .background(Ink.raised, in: Capsule()).frame(minHeight: 44)
        }.buttonStyle(Press()).accessibilityLabel(empty ? "Connect a provider" : "Provider and model, \(routeTitle)").accessibilityIdentifier(empty ? "connectProvider" : "route")
    }
    private var composer: some View {
        VStack(spacing: 5) {
                if reader.active != nil { Button {reader.stop()} label:{Label("Stop reading aloud",systemImage:"stop.circle")}.font(.subheadline).frame(minHeight:44) }
                if studio.thread != nil { routeButton.transition(motion.appear) }
                if studio.thread != nil && studio.routeProvider == nil { Text("Provider removed. Start a new conversation to use another provider.").font(.footnote).foregroundStyle(Ink.accent).transition(motion.appear) }
                if let file = studio.uploadDraft {
                    HStack { Label(file.name,systemImage:"doc"); Spacer(); Button { studio.uploadDraft=nil } label: { Image(systemName:"xmark.circle.fill").frame(width:44,height:44) }.accessibilityLabel("Remove original file") }.font(.caption).padding(.horizontal)
                }
                if studio.imageDraft != nil {
                    HStack { Label("Image attached",systemImage:"photo"); Spacer(); Button { withAnimation(motion.feedback) { studio.imageDraft = nil } } label: { Image(systemName:"xmark.circle.fill").frame(width:44,height:44) }.accessibilityLabel("Remove image") }.font(.caption).padding(.horizontal).transition(motion.appear)
                }
                HStack(alignment:.bottom,spacing:4) {
                    Button { composing = false; toolsSheet = true } label: { Image(systemName:studio.sharedDrafts.isEmpty ? "plus.circle" : "tray.full.fill").font(.title3).frame(width:44,height:44).contentTransition(motion.glyph) }.buttonStyle(Press()).accessibilityLabel("Chat tools").accessibilityIdentifier("chat-tools")
                    TextField("Message Permuse…",text:$studio.draft,axis:.vertical).lineLimit(1...6).textFieldStyle(.plain).font(.body).focused($composing).accessibilityLabel("Message").accessibilityIdentifier("composer").padding(.vertical,12).padding(.leading,14)
                    ZStack {
                        if studio.busyHere {
                            Button { studio.stop(); pulse += 1 } label: { Image(systemName:"stop.fill").frame(width:44,height:44).foregroundStyle(Ink.canvas).background(Ink.accent,in:Circle()).contentTransition(motion.glyph) }.buttonStyle(Press()).accessibilityLabel("Stop response").accessibilityIdentifier("stop").transition(motion.appear)
                        } else if !studio.ephemeral, let command = AssistantCommand.parse(studio.draft) {
                            Button { composing = false; studio.runCommand(command) } label: { Image(systemName:command.destination.icon).frame(width:44,height:44).foregroundStyle(Ink.canvas).background(Ink.accent,in:Circle()) }.buttonStyle(Press()).accessibilityLabel("Open " + command.destination.title).accessibilityIdentifier("run-command")
                        } else {
                            Button { composing = false; follow = true; studio.send(); pulse += 1 } label: { Image(systemName:"arrow.up").font(.body.weight(.bold)).frame(width:44,height:44).foregroundStyle(studio.canSend ? Ink.canvas : Ink.muted).background(studio.canSend ? Ink.accent : Ink.raised,in:Circle()).contentTransition(motion.glyph) }.buttonStyle(Press()).disabled(!studio.canSend).accessibilityLabel("Send message").accessibilityIdentifier("send").transition(motion.appear)
                        }
                    }.frame(width:44,height:44).animation(motion.feedback,value:studio.busyHere)
                }.padding(5).floating(28).animation(motion.feedback,value:studio.canSend)
                if let id = studio.working, !studio.busyHere { Button("View active reply") { studio.open(id) }.font(.caption).frame(minHeight:44).transition(motion.appear) }
        }.animation(motion.selection,value:studio.imageDraft != nil).frame(maxWidth:640).padding(.horizontal,14).padding(.vertical,5)
    }
}
struct MessageRow: View, Equatable {
    static func == (lhs: Self,rhs: Self) -> Bool { lhs.entry == rhs.entry && lhs.model == rhs.model }
    var entry: Entry; var model: String
    @AppMotion private var motion
    var body: some View {
        if entry.role == .user {
            HStack { Spacer(minLength:20); VStack(alignment:.leading,spacing:7) { if let file = entry.upload { Label(file.name,systemImage:"doc").font(.caption) }; if entry.imageID != nil { Label("Attached image",systemImage:"photo").font(.caption).foregroundStyle(Ink.accent) }; Text(verbatim:entry.text).font(.body).textSelection(.enabled) }.padding(14).background(Ink.raised, in: RoundedRectangle(cornerRadius: 19)) }
        } else {
            VStack(alignment:.leading,spacing:9) {
                HStack(spacing:8) { Seal(size:23); Text(model).font(.caption.weight(.semibold)).foregroundStyle(Ink.muted).lineLimit(2) }.accessibilityElement(children:.combine).accessibilityLabel("Assistant, \(model)")
                if entry.state == .writing && entry.text.isEmpty { Waiting().transition(motion.appear) }
                else if !entry.text.isEmpty {
                    if entry.state == .writing { Text(verbatim:entry.text).font(.body).lineSpacing(4).textSelection(.enabled) } else { AnswerView(text:entry.text,entry:entry) }
                }
                if let elapsed = entry.elapsed {
                    HStack { Label(String(format:"%.1f s",elapsed),systemImage:"clock"); if let total = entry.usage?.total { Text("· " + String(total) + " tokens") } }.font(.caption).foregroundStyle(Ink.muted).transition(motion.appear)
                }
                if let note = entry.note { Label(note,systemImage:entry.state == .stopped ? "stop.circle" : "exclamationmark.circle").font(.footnote).foregroundStyle(Ink.accent).transition(motion.appear) }
                if !entry.text.isEmpty && entry.state != .writing { CopyControl(text:entry.text,label:"Copy reply").transition(motion.appear) }
            }.frame(maxWidth:.infinity,alignment:.leading).animation(motion.feedback,value:entry.state)
        }
    }
}
struct RouteSheet: View {
    @EnvironmentObject var studio:Studio; @Environment(\.dismiss) var dismiss
    var body: some View {
        NavigationStack {
            Group {
                if let t = studio.thread, t.sharedText == nil || t.isRevision == true {
                    ScrollView { VStack(alignment:.leading,spacing:18) {
                        Kicker("Pinned to this thread")
                        VStack(alignment: .leading, spacing: 4) {
                            Text(ModelName.display(t.route.model)).font(.title2)
                            Text(t.route.model).font(.system(.footnote, design: .monospaced)).foregroundStyle(Ink.muted).textSelection(.enabled)
                        }
                        Text(studio.routeProvider?.name ?? t.route.providerName)
                        if let p = studio.routeProvider { Text(p.base).font(.system(.footnote,design:.monospaced)).foregroundStyle(Ink.muted) }
                        NoteBox(icon:"pin",text:"Every message in this conversation goes to the same provider and model. Start a new conversation to change them.")
                        Button { studio.newChat(); dismiss() } label:{ ActionLabel(title:"Start new conversation",icon:"square.and.pencil",filled:true) }.buttonStyle(Press())
                    }.padding(20) }
                } else { ModelList(fixed:nil) { dismiss() } }
            }.canvas().navigationTitle("Conversation route").navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement:.confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
