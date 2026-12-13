import SwiftUI

private struct EditorRequest: Identifiable { var id = UUID(); var existing: Provider?; var nim = false; var openAI = false }
struct ProvidersView: View {
    @EnvironmentObject var studio: Studio
    @AppMotion private var motion
    @State private var editor: EditorRequest?
    var body: some View {
        NavigationStack {
            ScrollView { VStack(alignment:.leading,spacing:24) {
                Intro(index:"03   /   Connections",title:"Providers",detail:"Choose where your messages go.")
                if !studio.library.providers.isEmpty {
                    VStack(alignment:.leading,spacing:10) { Kicker("Your providers"); ForEach(studio.library.providers) { p in
                        NavigationLink { ProviderDetail(id:p.id) } label: {
                            VStack(alignment:.leading,spacing:10) {
                                HStack(alignment:.firstTextBaseline) { Text(p.name).font(.headline); Spacer(); Image(systemName:"chevron.right").font(.caption) }; Text(p.host).font(.system(.footnote,design:.monospaced)).foregroundStyle(Ink.muted)
                                Label(studio.scanning.contains(p.id) ? "Discovering models…" : studio.discoveryNotes[p.id] != nil ? "Discovery needs attention" : "\(p.models.count) available · \(p.selected.map(ModelName.display) ?? "No model selected")",systemImage:studio.discoveryNotes[p.id] != nil ? "exclamationmark.circle" : "square.stack.3d.up").font(.caption).foregroundStyle(Ink.accent).multilineTextAlignment(.leading)
                            }.padding(.vertical, 10).overlay(alignment:.bottom) { Divider() }.animation(motion.feedback,value:studio.scanning.contains(p.id))
                        }.buttonStyle(Press()).accessibilityIdentifier("provider-\(p.name)")
                    }.animation(motion.selection,value:studio.library.providers.map { $0.id }) }
                }
                VStack(alignment:.leading,spacing:10) {
                    Kicker("Add a connection")
                    Button { editor = EditorRequest(openAI:true) } label:{ HStack(spacing:12) { Image(systemName:"bubble.left.and.bubble.right").font(.title2).foregroundStyle(Ink.accent); VStack(alignment:.leading,spacing:5) { Text("OpenAI API").font(.headline); Text("Chat, web search and images with an API key").font(.footnote).foregroundStyle(Ink.muted) }; Spacer(); Image(systemName:"plus.circle").foregroundStyle(Ink.accent) }.padding(.vertical,10) }.buttonStyle(Press()).accessibilityIdentifier("addOpenAI")
                    Button { withAnimation(motion.selection) { editor = EditorRequest(nim:true) } } label:{ HStack(alignment:.center,spacing:12) { Image(systemName:"cpu").font(.title2).foregroundStyle(Ink.accent).accessibilityHidden(true); VStack(alignment:.leading,spacing:5) { Text("NVIDIA NIM").font(.headline); Text("Hosted API preset").font(.footnote).foregroundStyle(Ink.muted) }; Spacer(); Image(systemName:"plus.circle").foregroundStyle(Ink.accent) }.padding(.vertical, 10) }.buttonStyle(Press()).accessibilityIdentifier("addNIM")
                    Button { withAnimation(motion.selection) { editor = EditorRequest() } } label:{ HStack(spacing:12) { Image(systemName:"server.rack").foregroundStyle(Ink.accent); Text("Custom provider"); Spacer(); Image(systemName:"plus.circle").foregroundStyle(Ink.muted) }.frame(minHeight:48) }.buttonStyle(Press()).accessibilityIdentifier("addCustom")
                }
                NoteBox(icon:"lock.shield",text:"No Permuse account or relay. Prompts and conversation context go directly to the selected provider when you send. Its own data policy applies.")
            }.padding(20).frame(maxWidth:640) }.canvas().navigationTitle("Providers").navigationBarTitleDisplayMode(.inline)
            .sheet(item:$editor) { request in ProviderEditor(existing:request.existing,nim:request.nim,openAI:request.openAI).environmentObject(studio) }
        }
    }
}
struct ProviderEditor: View {
    @EnvironmentObject var studio:Studio; @Environment(\.dismiss) var dismiss
    let existing:Provider?
    @State private var name:String
    @State private var base:String
    @State private var key = ""
    @State private var model = ""
    @State private var fileParts: Bool
    @State private var usage:Bool
    @State private var stream:Bool
    @State private var replace = false
    @State private var error: String?
    init(existing:Provider?,nim:Bool,openAI:Bool = false) {
        self.existing = existing; _fileParts = State(initialValue:existing?.fileParts ?? false); _usage = State(initialValue:existing?.requestUsage ?? false); _name = State(initialValue:existing?.name ?? (openAI ? "OpenAI" : nim ? "NVIDIA NIM" : "")); _base = State(initialValue:existing?.base ?? (openAI ? "https://api.openai.com/v1" : nim ? Endpoint.nvidia : "")); _stream = State(initialValue:existing?.stream ?? true)
    }
    private func save() {
        do { _ = try studio.saveProvider(existing:existing?.id,name:name,base:base,key:existing == nil || replace ? key : nil,manual:model,stream:stream,requestUsage:usage,fileParts:fileParts); key = ""; dismiss() } catch { self.error = error.localizedDescription }
    }
    var body: some View {
        NavigationStack { Form {
            Section { TextField("Display name",text:$name).accessibilityIdentifier("name"); if existing == nil { TextField("https://api.example.com/v1",text:$base).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityLabel("Base URL").accessibilityIdentifier("base") } else { Text(base).textSelection(.enabled).font(.system(.footnote,design:.monospaced)) } } header:{ Text("Destination") } footer:{ Text(existing == nil ? "Use the provider’s HTTPS API root, with its version path. Do not add /models or /chat/completions." : "The destination is fixed to protect your key and old conversations. Add a new provider for a different URL.") }
            Section { if existing != nil { Toggle("Change stored key",isOn:$replace) }; if existing == nil || replace { SecureField("Bearer key (optional)",text:$key).textInputAutocapitalization(.never).autocorrectionDisabled().privacySensitive().accessibilityIdentifier("apiKey") } } header:{ Text("Credential") } footer:{ Text(existing != nil && replace ? "Leave blank to remove the existing key. Changes apply on Save." : "Stored in this iPhone’s Keychain, not included in the library or synced. Leave blank for a keyless endpoint.") }
            Section { TextField("Exact model ID (optional)",text:$model).textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("manualOnSave"); Toggle("Accept original file attachments",isOn:$fileParts); Toggle("Stream responses",isOn:$stream); if stream { Toggle("Request token counts",isOn:$usage) } } header:{ Text("Compatibility") } footer:{ Text("Saving starts model discovery. If listing is unavailable, enter the provider’s exact chat model ID. Enable original files only if your provider supports file parts in chat completions.") }
        }.scrollContentBackground(.hidden).background(Ink.canvas).navigationTitle(existing == nil ? "New provider" : "Edit provider").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Cancel") { key = ""; dismiss() } }; ToolbarItem(placement:.confirmationAction) { Button("Save",action:save).disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || base.isEmpty).accessibilityIdentifier("saveProvider") } }
            .alert("Check provider settings",isPresented:Binding(get:{error != nil},set:{if !$0 {error = nil}})) { Button("OK") { error = nil } } message:{ Text(error ?? "") }
        }.presentationDragIndicator(.visible)
    }
}
struct ProviderDetail: View {
    let id:UUID; @EnvironmentObject var studio:Studio; @Environment(\.dismiss) var dismiss
    @State private var editing = false
    @State private var selecting = false
    @State private var deleting = false
    @State private var error: String?
    @AppMotion private var motion
    var body: some View {
        Group { if let p = studio.provider(id) {
            ScrollView { VStack(alignment:.leading,spacing:20) {
                Intro(index:"Provider profile",title:p.name,detail:p.base)
                VStack(alignment:.leading,spacing:12) { Kicker("Model catalog"); Text(p.selected.map(ModelName.display) ?? "No model selected").font(.headline)
                    if let id = p.selected { Text(id).font(.system(.caption, design: .monospaced)).foregroundStyle(Ink.muted).textSelection(.enabled) }
                    if studio.scanning.contains(id) { Label("Discovering models…",systemImage:"magnifyingglass").font(.footnote).foregroundStyle(Ink.accent) }
                    else if let note = studio.discoveryNotes[id] { NoteBox(icon:"exclamationmark.circle",text:"\(note) You can still choose a cached model or enter an ID manually.") }
                    else if let checked = p.checked { Text("\(p.discovered.count) discovered · Updated \(checked.formatted(date:.abbreviated,time:.shortened))").font(.footnote).foregroundStyle(Ink.muted) }
                    Button { withAnimation(motion.selection) { selecting = true } } label:{ ActionLabel(title:"Choose or enter model",filled:true) }.buttonStyle(Press()).accessibilityIdentifier("chooseModel")
                    Button { studio.refresh(id) } label: { Label("Refresh catalog",systemImage:"arrow.clockwise").frame(minHeight:44) }.buttonStyle(Press()).disabled(studio.scanning.contains(id))
                }.padding(.vertical, 10)
                Button { withAnimation(motion.selection) { editing = true } } label:{ ActionLabel(title:"Edit provider",icon:"slider.horizontal.3") }.buttonStyle(Press())
                Button("Remove provider",role:.destructive) { withAnimation(motion.selection) { deleting = true } }.frame(minHeight:44)
            }.padding(20).frame(maxWidth:640) }.canvas()
            .sheet(isPresented:$editing) { ProviderEditor(existing:p,nim:false).environmentObject(studio) }
            .sheet(isPresented:$selecting) { NavigationStack { ModelList(fixed:id) { selecting = false }.navigationTitle("Choose model").navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement:.cancellationAction) { Button("Close") { selecting = false } } } }.presentationDragIndicator(.visible) }
        } else { Text("Provider removed").canvas() } }.navigationTitle("Provider").navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Remove this provider and its key?",isPresented:$deleting,titleVisibility:.visible) { Button("Remove provider",role:.destructive) { do { try studio.deleteProvider(id); dismiss() } catch { self.error = error.localizedDescription } }; Button("Cancel",role:.cancel) {} } message:{ Text("Saved conversations remain readable. Permuse will not send them to another provider.") }
        .alert("Could not remove provider",isPresented:Binding(get:{error != nil},set:{if !$0 {error = nil}})) { Button("OK") { error = nil } } message:{ Text(error ?? "") }
    }
}
struct ModelList: View {
    let fixed: UUID?; let done: () -> Void
    @EnvironmentObject var studio:Studio
    @State private var selected: UUID?
    @State private var search = ""
    @State private var manual = ""
    @State private var error: String?
    @State private var manualOpen = false
    @AppMotion private var motion
    init(fixed:UUID?,done:@escaping () -> Void) { self.fixed = fixed; self.done = done; _selected = State(initialValue:fixed) }
    var body: some View {
        let current = selected ?? fixed ?? studio.library.chosen ?? studio.library.providers.first?.id
        let p = studio.provider(current)
        List {
            if fixed == nil { Section("Provider") { Picker("Provider",selection:Binding<UUID?>(get:{current},set:{ newValue in withAnimation(motion.selection) { selected = newValue; search = ""; manual = "" } })) { ForEach(studio.library.providers) { x in Text(x.name).tag(Optional(x.id)) } } } }
            if let p {
                Section { DisclosureGroup(isExpanded:$manualOpen) {
                    TextField("Exact model ID",text:$manual).textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("manualID")
                    Button("Use manual ID") { choose(manual,p.id,true) }.disabled(manual.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty).accessibilityIdentifier("useManual")
                } label:{ Label("Enter model ID manually",systemImage:"keyboard") } } footer:{ Text("For chat-capable models that are missing from discovery. Only new conversations use this choice.") }
                Section { TextField("Search models",text:$search).textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("searchModels")
                    if studio.scanning.contains(p.id) { Text("Discovering models…").foregroundStyle(Ink.muted) }
                    if let note = studio.discoveryNotes[p.id] { Text(note).font(.footnote).foregroundStyle(Ink.accent) }
                    let matches = p.models.filter { ModelName.matches($0, query: search) }
                    if matches.isEmpty { Text(p.models.isEmpty ? "No cached models. Refresh or enter an ID above." : "No matching models.").foregroundStyle(Ink.muted) }
                    ForEach(matches,id:\.self) { m in Button { choose(m,p.id,false) } label:{
                        HStack {
                            VStack(alignment:.leading,spacing:4) {
                                Text(ModelName.display(m)).foregroundStyle(Ink.paper).fixedSize(horizontal:false,vertical:true)
                                Text(m).font(.system(.caption,design:.monospaced)).foregroundStyle(Ink.muted)
                                if p.manual.contains(m) { Text("Manual ID").font(.caption).foregroundStyle(Ink.muted) }
                            }
                            Spacer(); if m == p.selected { Image(systemName:"checkmark").foregroundStyle(Ink.accent) }
                        }.frame(minHeight:44)
                    }.accessibilityAddTraits(m == p.selected ? .isSelected : []).accessibilityIdentifier("model-\(m)") }
                } header:{ Text("Catalog · \(p.name)") } footer:{ Text("Providers can list non-chat models too. Pick a model that supports text chat completions.") }
            }
        }.listStyle(.plain).scrollContentBackground(.hidden).background(Ink.canvas).alert("Check model ID",isPresented:Binding(get:{error != nil},set:{if !$0 {error = nil}})) { Button("OK") { error = nil } } message:{ Text(error ?? "") }
    }
    private func choose(_ value:String,_ id:UUID,_ isManual:Bool) { do { try studio.useModel(value,provider:id,manual:isManual); withAnimation(motion.selection) { done() } } catch { self.error = error.localizedDescription } }
}
