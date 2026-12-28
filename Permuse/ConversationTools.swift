import SwiftUI
import UniformTypeIdentifiers

struct MarkdownDocument: FileDocument {
    static let readableContentTypes = [UTType(filenameExtension:"md") ?? .plainText]
    var text: String
    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws { text = String(decoding:configuration.file.regularFileContents ?? Data(),as:UTF8.self) }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents:Data(text.utf8)) }
}

struct BranchPicker: View {
    @EnvironmentObject var studio: Studio
    @Environment(\.dismiss) var dismiss
    let entry: Entry
    var body: some View {
        NavigationStack { List {
            Section { Text("Copy the conversation through this message. The selected provider receives the copied history, including images, only when you send a new message.").font(.footnote) }
            ForEach(studio.library.providers) { p in Section(p.name) { ForEach(p.models,id:\.self) { model in
                Button {
                    studio.deferUntilSheetDismiss { studio.branch(at: entry.id, to: .init(providerID: p.id, providerName: p.name, model: model)) }
                    dismiss()
                } label: { VStack(alignment:.leading) { Text(ModelName.display(model)); Text(model).font(.caption).foregroundStyle(.secondary) } }
            } } }
        }.folioForm().navigationTitle("Branch from here").toolbar { Button("Cancel") { dismiss() } } }
    }
}

struct ConversationTools: View {
    @EnvironmentObject var studio: Studio
    @Environment(\.dismiss) var dismiss
    @AppMotion private var motion
    let jump: (UUID) -> Void
    @State private var search = ""
    @State private var name = ""
    @State private var instructions = ""
    @State private var editingDraft = false
    @State private var temporary: TemporarySession?
    @State private var exporting = false
    @State private var document = MarkdownDocument(text:"")
    @State private var failure: String?
    @State private var saved = false
    @AppStorage("chat.readingSize") private var readingSizeRaw = ChatReadingSize.standard.rawValue

    var body: some View {
        // One sheet owns the entire flow. Swap its content instead of stacking
        // a second presentation over three picker and editor presenters.
        Group {
            if let session = temporary {
                NavigationStack {
                    TemporaryRoom(studio: session.studio) { temporary = nil }
                }.id(session.id)
            } else {
                NavigationStack { tools }
            }
        }
        .interactiveDismissDisabled(temporary != nil)
        .fileExporter(isPresented: $exporting, document: document, contentType: MarkdownDocument.readableContentTypes[0],
                      defaultFilename: "Permuse conversation.md") { result in
            if case .failure(let error) = result { failure = error.localizedDescription }
        }
        .alert("Chat tools", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK") {}
        } message: { Text(failure ?? "") }
    }

    private var tools: some View {
        List {
            if !studio.sharedDrafts.isEmpty {
                Section("Shared inbox") {
                    ForEach(Array(studio.sharedDrafts.enumerated()), id: \.element) { index, url in
                        Button("Open shared draft \(index + 1)") {
                            studio.deferUntilSheetDismiss { studio.importDraft(url) }
                            dismiss()
                        }
                    }
                }
            }
            if studio.hasSharedFiles { SharedFileInboxView(close: { dismiss() }) }
            Section {
                Button("Start temporary chat", systemImage: "theatermasks") { temporary = TemporarySession(parent: studio) }
                    .accessibilityIdentifier("tools-temporary-chat")
                Button("Edit draft full screen", systemImage: "arrow.up.left.and.arrow.down.right") { editingDraft = true }
                    .disabled(!studio.pendingPhotoImports.isEmpty)
                    .fullScreenCover(isPresented: $editingDraft) { LongComposer().environmentObject(studio) }
                ChatPhotoImportButtons(finished: { dismiss() })
                NavigationLink { ComposerSettings() } label: {
                    Label("Customize composer", systemImage: "slider.horizontal.3")
                }.accessibilityIdentifier("customize-composer")
            } header: { Text("Compose") } footer: {
                Text("Up to four photos. Permuse removes metadata and prepares each photo for a model with image input.")
            }.listRowBackground(Ink.surface)
            Section("Reading") {
                Picker("Chat reading size", selection: $readingSizeRaw) {
                    ForEach(ChatReadingSize.allCases) { size in Text(size.title).tag(size.rawValue) }
                }
                .pickerStyle(.menu)
                .accessibilityValue((ChatReadingSize(rawValue: readingSizeRaw) ?? .standard).title)
                .accessibilityIdentifier("chat-reading-size")
                Text("Change message text size without changing the rest of your iPhone.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            DeviceToolLinks(close: { dismiss() })
            Section("Workspace tools") {
                NavigationLink { presets } label: { Label("Model presets", systemImage: "slider.horizontal.3") }
                NavigationLink { ReadingOptions() } label: { Label("Reading options", systemImage: "textformat.size") }
                NavigationLink { MediaLab() } label: { Label("Media lab", systemImage: "photo.stack") }.accessibilityIdentifier("media-lab")
                if !studio.ephemeral { NavigationLink("Documents & knowledge") { DocumentLab() } }
            }
            Section("Send controls") {
                NavigationLink("Privacy Shield & limits") { OutgoingReview() }
                if !studio.ephemeral { NavigationLink("Outbox") { OutboxView(close: { dismiss() }) } }
            }
            if !studio.ephemeral {
                Section("Assistant tools") {
                    Toggle(isOn: $studio.autoLocationEnabled) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Live location & weather")
                                Text("Share approximate location with your chat provider for local questions. Weather also uses Open-Meteo.").font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: "location.fill").foregroundStyle(Ink.accent) }
                    }
                    ForEach([AssistantDestination.images, .skills, .plugins, .voice, .web, .canvas, .preview]) { destination in
                        Button { studio.pendingToolFromChat = destination; dismiss() } label: { Label(destination.title,systemImage:destination.icon) }
                            .accessibilityIdentifier("tool-" + destination.rawValue)
                    }
                }
            }
            WorkbenchLinks(close: { dismiss() })
            if let t = studio.thread { Section("This conversation") {
                NavigationLink("Compare prompt versions") {
                    RevisionPages(current:t,threads:studio.visibleThreads.filter { $0.project == t.project }) { id in
                        studio.deferUntilSheetDismiss { studio.requestOpen(id) }
                        dismiss()
                    }.navigationTitle("Versions")
                }
                NavigationLink { find(t) } label: { Label("Find in chat",systemImage:"magnifyingglass") }
                Button { document = MarkdownDocument(text:t.markdown); exporting = true } label: { Label("Export Markdown",systemImage:"square.and.arrow.up") }
                if let parent = t.parent,studio.visibleThreads.contains(where:{$0.id == parent}) {
                    Button {
                        studio.deferUntilSheetDismiss { studio.requestOpen(parent) }
                        dismiss()
                    } label: { Label("Open original chat",systemImage:"arrow.triangle.branch") }
                }
            } }
        }.folioForm().navigationTitle("Chat tools").navigationBarTitleDisplayMode(.inline).toolbar { Button("Done") { dismiss() } }
    }

    private var presets: some View {
        List { presetList; presetEditor }.folioForm().navigationTitle("Model presets").onChange(of:name) { _,v in if !v.isEmpty { saved = false } }
    }
    private var presetList: some View {
        Section("Start a chat with a preset") {
            let items: [ModelPreset] = studio.library.presets ?? []
            if items.isEmpty { Text("No presets yet").foregroundStyle(.secondary) }
            ForEach(items) { item in presetRow(item) }
        }
    }
    private func presetRow(_ item: ModelPreset) -> some View {
        let detail = [item.route.providerName,ModelName.display(item.route.model),item.effort?.title ?? "Auto"].joined(separator:" · ")
        return Button {
            studio.deferUntilSheetDismiss { studio.applyPreset(item) }
            dismiss()
        } label: { VStack(alignment:.leading) { Text(item.name); Text(detail).font(.caption).foregroundStyle(.secondary) } }
            .swipeActions { Button("Delete",role:.destructive) { withAnimation(motion.feedback) { studio.removePreset(item.id) } } }
    }
    private var presetEditor: some View {
        let parts: [String] = [studio.routeProvider?.name ?? "Choose a provider",studio.routeModel.map(ModelName.display) ?? "Choose a model",studio.reasoningEffort?.title ?? "Auto"]
        return Section("Save current settings") {
            Text(parts.joined(separator:" · ")).font(.footnote)
            TextField("Preset name",text:$name)
            TextField("Instructions (optional)",text:$instructions,axis:.vertical).lineLimit(2...6)
            Button(action:saveCurrentPreset) { Label(saved ? "Preset saved" : "Save preset",systemImage:saved ? "checkmark.circle" : "plus.circle").contentTransition(motion.glyph) }
                .disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || studio.routeModel == nil || studio.routeProvider == nil)
        }
    }
    private func saveCurrentPreset() { withAnimation(motion.feedback) { studio.savePreset(name,instructions:instructions); name = ""; instructions = ""; saved = true } }
    private func find(_ thread: ChatThread) -> some View {
        let results = search.isEmpty ? [] : thread.messages.filter { $0.text.localizedCaseInsensitiveContains(search) }
        return List { ForEach(results) { e in Button { jump(e.id); dismiss() } label: { VStack(alignment:.leading) { Text(e.role == .user ? "You" : ModelName.display(e.model ?? thread.route.model)).font(.caption).foregroundStyle(.secondary); Text(verbatim:e.text).lineLimit(3) } } } }.folioForm()
            .overlay { if results.isEmpty { ContentUnavailableView(search.isEmpty ? "Find a message" : "No matches",systemImage:"magnifyingglass") } }
            .searchable(text:$search,prompt:"Words in this conversation").navigationTitle("Find in chat")
    }
}
