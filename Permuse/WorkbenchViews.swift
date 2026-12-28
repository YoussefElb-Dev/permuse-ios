import SwiftUI
import LocalAuthentication

struct WorkbenchLinks: View {
    @EnvironmentObject var studio: Studio
    let close: () -> Void
    var body: some View {
        Section("Workspace") {
            NavigationLink("Projects and files") { DeskList(close:close) }
            NavigationLink("Search all chats") { ArchiveSearch(close:close) }
            NavigationLink("Bookmarks") { ArchiveSearch(saved:true,close:close) }
            NavigationLink("Prompt templates") { Templates(close:close) }
            NavigationLink("Usage and spending") { Spending() }
            NavigationLink("Privacy and shortcuts") { PrivacyControls() }
        }
        if let t = studio.thread {
            Section("Continue elsewhere") {
                NavigationLink("Conversation map") { ThreadMap(current:t,close:close) }
                NavigationLink("Create handoff brief") { Handoff(close:close) }
            }
        }
    }
}

/// Create the isolated store in the initiating action, before SwiftUI starts
/// resolving the presentation. No composer or images are copied from the parent.
@MainActor struct TemporarySession: Identifiable {
    let id = UUID()
    let studio: Studio

    init(parent: Studio) { studio = parent.temporary() }
}

struct TemporaryRoom: View {
    @ObservedObject var studio: Studio
    let close: () -> Void
    @FocusState private var composing: Bool
    #if DEBUG
    @State private var installedFixture = false
    #endif
    @State private var route = false
    @Environment(\.verticalSizeClass) private var heightClass
    private var compactEditing: Bool { composing && heightClass == .compact }

    var body: some View {
        VStack(spacing: 8) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        VStack(spacing: 10) {
                            if studio.thread == nil {
                                Image(systemName: "theatermasks").font(.system(size: 30, weight: .light))
                                    .frame(width: 64, height: 64).background(Ink.surface, in: Circle()).accessibilityHidden(true)
                            }
                            Text("Closing this chat discards it on this phone. Your provider’s retention policy still applies.")
                                .font(.footnote).foregroundStyle(Ink.muted)
                                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                            if studio.library.providers.isEmpty {
                                Text("Connect a provider in the Providers tab to send a message.")
                                    .font(.subheadline).multilineTextAlignment(.center)
                            } else {
                                Button { route = true } label: {
                                    HStack(spacing: 6) {
                                        Text(studio.routeModel.map(ModelName.display) ?? "Select model")
                                        Image(systemName: studio.thread == nil ? "chevron.down" : "pin").font(.caption2)
                                    }
                                    .font(.subheadline.weight(.medium)).foregroundStyle(Ink.paper)
                                    .padding(.horizontal, 16).padding(.vertical, 6).frame(minHeight: 44).floatingCapsule()
                                }
                                .buttonStyle(Press()).disabled(studio.thread != nil)
                            }
                        }.padding(.vertical, 12).frame(maxWidth: .infinity)
                        ForEach(studio.thread?.messages ?? []) { entry in
                            temporaryMessage(entry).id(entry.id)
                        }
                    }.padding(.horizontal, 4)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: studio.thread?.messages.last?.id) { _, id in
                    if let id { proxy.scrollTo(id, anchor: .bottom) }
                }
                .onChange(of: studio.thread?.messages.last?.state) { _, state in
                    if state == .complete, let id = studio.thread?.messages.last?.id { proxy.scrollTo(id, anchor: .bottom) }
                }
            }
            if !studio.draftPhotos.isEmpty && !compactEditing { DraftPhotoStrip(photos: $studio.draftPhotos) }
            if studio.routeProvider != nil, studio.thread == nil, !compactEditing {
                PhotoRouteHint { composing = false; route = true }
            }
            ComposerPanel(focused: composing, busy: studio.busyHere || !studio.pendingPhotoImports.isEmpty) {
                ChatDraftEditor(text: $studio.composerText, focused: $composing, placeholder: "Temporary message")
                    .focusedValue(\.permuseSendMessage, composing && (studio.canSend || studio.canRunOffline) ? submit : nil)
            } actions: {
                ChatPhotoImportButtons(inline: true)
                if !studio.draftPhotos.isEmpty {
                    Text("\(studio.draftPhotos.count) / \(ImagePrompt.maxPhotos)")
                        .font(.footnote.monospacedDigit()).foregroundStyle(Ink.muted)
                        .accessibilityLabel("\(studio.draftPhotos.count) photos attached")
                        .accessibilityIdentifier("photo-limit-note")
                }
                Spacer(minLength: 2)
                if compactEditing {
                    Button { composing = false } label: { ComposerGlyph(name: "keyboard.chevron.compact.down") }
                        .accessibilityLabel("Dismiss keyboard")
                }
                if UserDefaults.standard.bool(forKey: "privacy.shield") {
                    NavigationLink { OutgoingReview() } label: { ComposerGlyph(name: "checkmark.shield") }
                        .accessibilityLabel("Privacy Shield")
                }
                if studio.working != nil {
                    Button { studio.stop() } label: { ComposerGlyph(name: "stop.fill", primary: true) }
                        .accessibilityLabel("Stop response").accessibilityIdentifier("stop")
                } else if studio.offlineCommand != nil {
                    Button(action: submit) { ComposerGlyph(name: "cpu", primary: true) }
                        .disabled(!studio.canRunOffline)
                        .accessibilityLabel("Run on this iPhone").accessibilityIdentifier("run-offline")
                } else {
                    Button(action: submit) { ComposerGlyph(name: "arrow.up", primary: true) }
                        .disabled(!studio.canSend)
                        .accessibilityLabel("Send message").accessibilityIdentifier("send")
                }
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 8)
        .canvas()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("temporary-room-content")
        .navigationTitle("Temporary chat")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Close") { composing = false; studio.stop(); close() } }
        #if DEBUG
        .task {
            guard !installedFixture else { return }
            installedFixture = true
            await Task.yield()
            guard !Task.isCancelled else { return }
            ChatPhotoUITestFixture.install(in: studio)
        }
        #endif
        .sheet(isPresented: $route) { RouteSheet().environmentObject(studio) }
        .sheet(item: $studio.offlineRequest) { OfflineResultView(request: $0).environmentObject(studio) }
        .onDisappear { studio.stop() }
        .alert("Temporary chat", isPresented: Binding(get: { studio.notice != nil }, set: { if !$0 { studio.notice = nil } })) { Button("OK") {} } message: { Text(studio.notice ?? "") }
        .environmentObject(studio)
        .focusedSceneObject(studio)
    }

    private func submit() {
        composing = false
        studio.send()
    }

    private func temporaryMessage(_ entry: Entry) -> some View {
        let mine = entry.role == .user
        return VStack(alignment: .leading, spacing: 6) {
            if !mine {
                HStack(spacing: 6) {
                    Seal(size: 16, tint: Ink.paper)
                    Text(studio.routeModel.map(ModelName.display) ?? "Assistant")
                }.font(.caption.weight(.semibold)).foregroundStyle(Ink.muted)
            }
            if !entry.photoIDs.isEmpty { MessagePhotoStrip(ids: entry.photoIDs) }
            if !entry.text.isEmpty {
                Text(verbatim: entry.text).font(.body).foregroundStyle(Ink.paper).textSelection(.enabled)
            } else if entry.state == .writing { Waiting() }
            if let note = entry.note { Text(note).font(.footnote).foregroundStyle(Ink.muted) }
            if entry.state == .failed && entry.id == studio.thread?.messages.last?.id {
                Button("Retry", systemImage: "arrow.clockwise") { _ = studio.retry(entry.id) }
                    .frame(minHeight: 44).disabled(studio.working != nil || !studio.pendingPhotoImports.isEmpty)
            }
        }
        .padding(mine ? 12 : 0)
        .background(mine ? Ink.raised : Color.clear, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }
}

struct DeskList: View {
    @EnvironmentObject var studio: Studio; let close: () -> Void
    @State private var name = ""; @State private var instructions = ""
    var body: some View { List {
        NavigationLink("All uploaded files") { SourceShelf(project:nil,close:close) }
        Section("Projects") { ForEach(studio.library.workbench?.desks ?? []) { desk in
            NavigationLink(studio.canAccess(desk.id) ? desk.name : "Locked project") { ProjectRoom(desk:desk,close:close) }
        } }
        Section("Create project") { TextField("Name",text:$name); TextField("Project instructions",text:$instructions,axis:.vertical); Button("Create") { studio.updateBench{$0.desks.append(.init(name:name,instructions:instructions))}; name=""; instructions="" }.disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty) }
    }.folioForm().navigationTitle("Projects and files") }
}
struct ArchiveSearch: View {
    @EnvironmentObject var studio: Studio; var saved = false; let close: () -> Void
    @State private var term = ""; @State private var provider = ""; @State private var recent = false; @State private var filesOnly = false
    private func go(_ t: UUID,_ e: UUID) {
        studio.requestOpen(t) { studio.focusEntry = e; close() }
    }
    var body: some View { List {
        if saved { ForEach(studio.bench.clips.filter {term.isEmpty || $0.text.localizedCaseInsensitiveContains(term)}) { clip in Button { go(clip.thread,clip.entry) } label:{Text(verbatim:clip.text).lineLimit(5)}.swipeActions {Button("Remove",role:.destructive) {studio.updateBench{$0.clips.removeAll{$0.id == clip.id}}}} } }
        else {
            Section { TextField("Provider name",text:$provider); Toggle("Updated in the last 30 days",isOn:$recent); Toggle("With attachments",isOn:$filesOnly) }
            if !term.isEmpty { ForEach(studio.visibleThreads.filter{t in (provider.isEmpty || t.route.providerName.localizedCaseInsensitiveContains(provider)) && (!recent || t.updated.timeIntervalSinceNow > -2592000)}) { t in
                ForEach(t.messages.filter{$0.text.localizedCaseInsensitiveContains(term) && (!filesOnly || $0.imageID != nil || $0.upload != nil || $0.text.contains("[Source:"))}) { e in Button {go(t.id,e.id)} label:{VStack(alignment:.leading){Text(t.title).font(.caption);Text(verbatim:e.text).lineLimit(3)}} }
            } }
        }
    }.folioForm().searchable(text:$term,prompt:saved ? "Search bookmarks" : "Search message text").navigationTitle(saved ? "Bookmarks" : "Search all chats") }
}
struct ThreadMap: View {
    @EnvironmentObject var studio: Studio; let current: ChatThread; let close: () -> Void
    private var rows: [(ChatThread,Int)] {
        let all = studio.visibleThreads; var root = current; var seen = Set<UUID>()
        while let id = root.parent, seen.insert(id).inserted,let parent = all.first(where:{$0.id == id}) {root = parent}; seen.removeAll()
        var out:[(ChatThread,Int)] = []; func visit(_ t:ChatThread,_ depth:Int){guard seen.insert(t.id).inserted else{return};out.append((t,depth));for child in all where child.parent == t.id {visit(child,depth+1)}};visit(root,0);return out
    }
    var body: some View { List { ForEach(rows,id:\.0.id) { t,depth in Button { studio.requestOpen(t.id) { close() } } label:{ VStack(alignment:.leading){Label(t.title,systemImage:depth == 0 ? "bubble.left" : "arrow.triangle.branch");Text(ModelName.display(t.route.model)).font(.caption);if let parent = t.parent,let fork = t.forkEntry,let e = studio.visibleThreads.first(where:{$0.id == parent})?.messages.first(where:{$0.id == fork}) {Text(verbatim:e.text).font(.caption).lineLimit(1)} }.padding(.leading,CGFloat(min(depth,5)*12)) } } }.folioForm().navigationTitle("Conversation map") }
}
struct Templates: View {
    @EnvironmentObject var studio: Studio; let close: () -> Void
    @State private var name = ""; @State private var prompt = ""
    var body: some View { List { ForEach(studio.bench.forms) { form in NavigationLink(form.name){ FillTemplate(form:form,close:close) }.swipeActions {Button("Delete",role:.destructive){studio.updateBench{$0.forms.removeAll{$0.id == form.id}}}} };Section("New template"){TextField("Name",text:$name);TextField("Review [language] code for [concern]",text:$prompt,axis:.vertical);Button("Save template"){studio.updateBench{$0.forms.append(.init(name:name,body:prompt))};name="";prompt=""}.disabled(name.isEmpty || prompt.isEmpty)} }.folioForm().navigationTitle("Templates") }
}
struct FillTemplate: View {
    @EnvironmentObject var studio: Studio; let form: PromptForm; let close: () -> Void
    @State private var values:[String:String] = [:]
    var body: some View {Form{ForEach(form.fields,id:\.self){field in TextField(field,text:Binding(get:{values[field] ?? ""},set:{values[field]=$0}))};Text(form.fill(values));Button("Add to draft"){studio.draft += (studio.draft.isEmpty ? "" : "\n\n") + form.fill(values);close()}.disabled(form.fields.contains{(values[$0] ?? "").isEmpty})}.folioForm().navigationTitle(form.name)}
}
struct Handoff: View {
    @EnvironmentObject var studio: Studio
    let close: () -> Void
    @State private var brief = ""
    @State private var error = ""
    @State private var job: Task<Void,Never>?
    var body: some View {
        Form {
            Text("Ask this chat’s provider to summarize its most recent 80,000 characters. Review the brief before starting a new chat.")
            Button(studio.preparingBrief ? "Preparing…" : "Generate brief") { generate() }
                .disabled(studio.preparingBrief || studio.working != nil)
            if !error.isEmpty { Text(error).font(.footnote) }
            TextEditor(text:$brief).frame(minHeight:180)
            Button("Start chat with edited brief") { studio.startBrief(brief) { close() } }
                .disabled(brief.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || studio.preparingBrief)
        }.folioForm().navigationTitle("Handoff").onDisappear { job?.cancel() }
    }
    private func generate() {
        error = ""
        job = Task {
            do { brief = try await studio.handoff() }
            catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
}
struct Spending: View {
    @EnvironmentObject var studio: Studio; @State private var input=""; @State private var output=""; @State private var budget=""; @State private var key=""
    private var routes:[ChatRoute] {var seen=Set<String>();return studio.bench.events.map(\.route).filter{seen.insert(Workbench.key($0)).inserted}}
    var body:some View {List{let b=studio.bench;Section("This month"){Text("Estimated: " + b.month.compactMap(b.estimate).reduce(0,+).formatted(.currency(code:"USD")));Text("Unpriced replies: \(b.month.filter{b.estimate($0) == nil}.count)");ForEach(routes,id:\.selfKey){r in let events=b.month.filter{Workbench.key($0.route)==r.selfKey};VStack(alignment:.leading){Text(r.providerName + " · " + r.model);Text("\(events.compactMap{$0.tokens?.total}.reduce(0,+)) reported tokens · \(events.filter{$0.tokens?.total == nil}.count) unreported").font(.caption)}}};Section("Prices in USD per million tokens"){Picker("Model",selection:$key){Text("Choose model").tag("");ForEach(routes,id:\.selfKey){r in Text(r.providerName + " · " + r.model).tag(r.selfKey)}};TextField("Input price",text:$input).keyboardType(.decimalPad);TextField("Output price",text:$output).keyboardType(.decimalPad);Button("Save prices"){if let a=Double(input),let c=Double(output),a.isFinite,c.isFinite,a>=0,c>=0 {studio.updateBench{$0.rates[key]=Rate(input:a,output:c)}}}.disabled(key.isEmpty)};Section("Monthly budget"){Text("Alert threshold: \(b.budget.formatted(.currency(code:"USD")))");TextField("Budget in USD",text:$budget).keyboardType(.decimalPad);Button("Set budget"){if let v=Double(budget),v.isFinite,v>=0 {studio.updateBench{$0.budget=v}}}}}.folioForm().navigationTitle("Usage and spending").onChange(of:key){_,k in input=studio.bench.rates[k].map{String($0.input)} ?? "";output=studio.bench.rates[k].map{String($0.output)} ?? ""}}
}
extension ChatRoute { var selfKey:String {Workbench.key(self)} }
