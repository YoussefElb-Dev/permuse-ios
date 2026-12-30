import SwiftUI

private struct EditorRequest: Identifiable { var id = UUID(); var existing: Provider?; var nim = false; var openAI = false }

struct ProvidersView: View {
    @EnvironmentObject private var studio: Studio
    @Environment(\.dynamicTypeSize) private var type
    @AppMotion private var motion
    @State private var editor: EditorRequest?
    @State private var exportDocument: ProviderExportDocument?
    @State private var exportError: String?

    var body: some View {
        NavigationStack {
            List {
                if !studio.library.providers.isEmpty {
                    Section("Saved providers") {
                        ForEach(studio.library.providers) { provider in
                            NavigationLink { ProviderDetail(id: provider.id) } label: {
                                connection(provider)
                            }.listRowBackground(Ink.surface).accessibilityIdentifier("provider-\(provider.name)")
                        }
                    }
                }
                Section {
                    addConnection("OpenAI API", "Chat, web search and images", "bubble.left.and.bubble.right", "addOpenAI", EditorRequest(openAI: true))
                    addConnection("NVIDIA NIM", "Connect with your NVIDIA key", "cpu", "addNIM", EditorRequest(nim: true))
                    addConnection("Custom provider", "Enter an HTTPS API address", "server.rack", "addCustom", EditorRequest())
                } header: { Text(studio.library.providers.isEmpty ? "Connect a provider" : "Add a connection") } footer: {
                    NoteBox(icon: "lock.shield", text: "Keys stay in your iPhone’s Keychain. Messages and attachments go directly to the provider you choose.")
                }
            }
            .folioForm().navigationTitle("Providers").navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink { AppearancePanel() } label: {
                        HStack(spacing: Space.sm) {
                            if !type.isAccessibilitySize {
                                Image(systemName: "paintpalette").accessibilityHidden(true)
                            }
                            Text("Appearance").font(.subheadline.weight(.medium))
                        }
                    }
                    .accessibilityLabel("Appearance").accessibilityIdentifier("open-appearance")
                }
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        do { exportDocument = try ProviderExportDocument(providers: studio.library.providers) }
                        catch { exportError = error.localizedDescription }
                    } label: { Label("Export settings", systemImage: "square.and.arrow.up") }
                    .disabled(studio.library.providers.isEmpty)
                    .accessibilityHint("Saves provider settings without API keys or conversations.")
                    .accessibilityIdentifier("exportProviderSettings")
                }
            }
            .sheet(item: $editor) { request in
                ProviderEditor(existing: request.existing, nim: request.nim, openAI: request.openAI).environmentObject(studio)
            }
            .fileExporter(isPresented: Binding(get: { exportDocument != nil }, set: { if !$0 { exportDocument = nil } }), document: exportDocument,
                          contentType: ProviderExportDocument.readableContentTypes[0], defaultFilename: "Permuse provider settings.json") { result in
                if case .failure(let error) = result, (error as? CocoaError)?.code != .userCancelled { exportError = error.localizedDescription }
            }
            .alert("Provider settings", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
                Button("OK") { exportError = nil }
            } message: { Text(exportError ?? "") }
        }
    }

    private func connection(_ p: Provider) -> some View {
        let chosen = studio.library.chosen == p.id
        let route = studio.thread?.route
        let model = p.selected.map(ModelName.display) ?? "Choose a chat model"
        return VStack(alignment: .leading, spacing: Space.sm) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(verbatim: p.name).font(.headline).foregroundStyle(Ink.paper)
                Text(verbatim: p.host).font(.footnote.monospaced()).foregroundStyle(Ink.muted)
            }
            Label {
                Text(verbatim: chosen ? "Default for new chats · \(model)" : model)
            } icon: { Image(systemName: chosen ? "checkmark.circle.fill" : "bubble.left") }
                .font(.subheadline.weight(.medium)).foregroundStyle(chosen ? Ink.accent : Ink.paper)
            if let route, route.providerID == p.id {
                Label("Current chat · \(ModelName.display(route.model))", systemImage: "pin.fill")
                    .font(.footnote.weight(.medium)).foregroundStyle(Ink.muted).privacySensitive()
            }
            if studio.scanning.contains(p.id) {
                Label("Discovering models…", systemImage: "magnifyingglass").font(.footnote).foregroundStyle(Ink.muted)
            } else if studio.discoveryNotes[p.id] != nil {
                Label("Discovery needs attention", systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(Ink.warning)
            }
        }.fixedSize(horizontal: false, vertical: true).padding(.vertical, Space.sm)
    }

    private func addConnection(_ name: String, _ detail: String, _ icon: String, _ testID: String, _ request: EditorRequest) -> some View {
        Button { withAnimation(motion.selection) { editor = request } } label: {
            HStack(spacing: Space.md) {
                ToolSymbol(name: icon)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(name).font(.body.weight(.semibold)).foregroundStyle(Ink.paper)
                    Text(detail).font(.subheadline).foregroundStyle(Ink.muted)
                }.multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "plus").font(.subheadline.weight(.medium)).foregroundStyle(Ink.muted)
            }
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        }.listRowBackground(Ink.surface).accessibilityIdentifier(testID)
    }
}

/// A catalog can fail to refresh while a previously chosen model is still usable.
private struct ProviderCatalogStatus: View {
    let provider: Provider
    let scanning: Bool
    let note: String?
    @AppMotion private var motion

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            if scanning {
                Label("Discovering models…", systemImage: "magnifyingglass").font(.subheadline.weight(.semibold))
                if provider.models.isEmpty {
                    LoadingPlaceholder().frame(maxWidth: 224).frame(height: 12)
                    LoadingPlaceholder().frame(maxWidth: 136).frame(height: 12)
                }
            } else if let note {
                Label("Discovery needs attention", systemImage: "exclamationmark.circle").font(.subheadline.weight(.semibold)).foregroundStyle(Ink.warning)
                Text(verbatim: note).foregroundStyle(Ink.paper)
                Text(provider.models.isEmpty ? "Choose or enter model lets you save an exact ID without a catalog." : "Keep a cached model or enter an exact model ID.")
                    .foregroundStyle(Ink.muted)
            } else if let checked = provider.checked {
                Label("\(provider.discovered.count) discovered", systemImage: "checkmark.circle").font(.subheadline.weight(.semibold)).foregroundStyle(Ink.success)
                Text("Updated \(checked.formatted(date: .abbreviated, time: .shortened))").foregroundStyle(Ink.muted)
                if provider.discovered.isEmpty { Text("No model IDs were listed. Enter the provider’s exact chat model ID.") }
            } else {
                Label("Catalog not checked yet", systemImage: "tray").font(.subheadline.weight(.semibold))
            }
        }
        .font(.footnote).foregroundStyle(Ink.paper).fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine).animation(motion.feedback, value: scanning)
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
    @State private var responsesForPhotos: Bool
    @State private var replace = false
    @State private var error: String?
    init(existing:Provider?,nim:Bool,openAI:Bool = false) {
        _responsesForPhotos = State(initialValue: existing?.responsesForPhotos == true)
        self.existing = existing; _fileParts = State(initialValue:existing?.fileParts ?? false); _usage = State(initialValue:existing?.requestUsage ?? false); _name = State(initialValue:existing?.name ?? (openAI ? "OpenAI" : nim ? "NVIDIA NIM" : "")); _base = State(initialValue:existing?.base ?? (openAI ? "https://api.openai.com/v1" : nim ? Endpoint.nvidia : "")); _stream = State(initialValue:existing?.stream ?? true)
    }
    private var validEndpoint: Bool { (try? Endpoint.base(base)) != nil }

    private func save() {
        do { _ = try studio.saveProvider(existing:existing?.id,name:name,base:base,key:existing == nil || replace ? key : nil,manual:model,stream:stream,requestUsage:usage,fileParts:fileParts,responsesForPhotos:responsesForPhotos); key = ""; dismiss() } catch { self.error = error.localizedDescription }
    }
    var body: some View {
        NavigationStack { Form {
            Section {
                TextField("Display name", text: $name).accessibilityIdentifier("name")
                if existing == nil {
                    TextField("https://api.example.com/v1", text: $base).keyboardType(.URL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityLabel("Base URL").accessibilityIdentifier("base")
                    if !base.isEmpty && !validEndpoint {
                        Text(ProviderSetupDiagnostic.message(for: PortalError.badBase, operation: .catalog))
                            .font(.footnote).foregroundStyle(Ink.paper).accessibilityIdentifier("setupEndpointIssue")
                    }
                } else {
                    Text(verbatim: base).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                }
            } header: { Text("Destination") } footer: {
                Text(existing == nil ? "Use the provider’s HTTPS API root, including its version path. Leave off /models and /chat/completions." : "The destination is fixed to protect your key and saved conversations. Add a new provider for a different URL.")
            }
            Section {
                if existing != nil { Toggle("Change stored key", isOn: $replace) }
                if existing == nil || replace {
                    SecureField("Bearer key (optional)", text: $key).textInputAutocapitalization(.never)
                        .autocorrectionDisabled().privacySensitive().accessibilityIdentifier("apiKey")
                }
            } header: { Text("Credential") } footer: {
                Text(existing != nil && replace ? "Leave blank to remove the existing key. Changes apply on Save." : "Stored in this iPhone’s Keychain, not in the library or synced. Leave blank for a keyless endpoint.")
            }
            Section {
                TextField("Exact model ID (optional)", text: $model).textInputAutocapitalization(.never)
                    .autocorrectionDisabled().accessibilityIdentifier("manualOnSave")
            } header: { Text("Model discovery") } footer: {
                Text("Save checks the model catalog only. If listing isn’t supported, you can still save an exact model ID. Open the saved provider to see the result or try an optional test reply.")
            }
            Section {
                Toggle("Accept original file attachments", isOn: $fileParts)
                Toggle("Stream responses", isOn: $stream)
                if stream { Toggle("Request token counts", isOn: $usage) }
                Toggle("Use Responses API for photos", isOn: $responsesForPhotos)
                    .accessibilityIdentifier("responsesForPhotos")
            } header: { Text("Compatibility") } footer: {
                Text("Enable original files only if your provider accepts files. If Chat Completions misses pictures and your provider supports /responses, try Responses for photos. Requests with photos, including follow-ups, return a single reply without streaming.")
            }
        }.folioForm().navigationTitle(existing == nil ? "New provider" : "Edit provider").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Cancel") { key = ""; dismiss() } }; ToolbarItem(placement:.confirmationAction) { Button("Save",action:save).disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || !validEndpoint).accessibilityIdentifier("saveProvider") } }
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
            List {
                Section {
                    Text(verbatim: p.base).font(.footnote.monospaced()).foregroundStyle(Ink.muted)
                        .textSelection(.enabled).listRowBackground(Color.clear)
                }
                Section {
                    ProviderCatalogStatus(provider: p, scanning: studio.scanning.contains(id), note: studio.discoveryNotes[id])
                        .accessibilityIdentifier("setupCatalogResult")
                    Button { studio.refresh(id) } label: { Label("Check catalog", systemImage: "arrow.clockwise") }
                        .disabled(studio.scanning.contains(id)).accessibilityIdentifier("checkSetupCatalog")
                } header: { Text("1. Check model catalog") } footer: {
                    Text("Lists model IDs without sending a prompt. A listed model may not support chat.")
                }
                Section {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(p.selected.map(ModelName.display) ?? "No model selected").font(.headline).foregroundStyle(Ink.paper)
                        if let model = p.selected {
                            Text(verbatim: model).font(.system(.footnote, design: .monospaced)).foregroundStyle(Ink.muted).textSelection(.enabled)
                        }
                    }.fixedSize(horizontal: false, vertical: true).listRowBackground(Ink.surface)
                    Button { withAnimation(motion.selection) { selecting = true } } label: {
                        ActionLabel(title: "Choose or enter model", filled: true)
                    }.buttonStyle(Press()).accessibilityIdentifier("chooseModel").listRowBackground(Ink.surface)
                } header: { Text("2. Choose a chat model") }
                Section {
                    if let model = p.selected {
                        ProviderReplyCheck(provider: p, model: model)
                            .id([model, p.photoAPI, String(p.stream)])
                    } else {
                        Text("Choose a model or enter its exact ID to try a test reply.").foregroundStyle(Ink.muted)
                    }
                } header: { Text("3. Optional test reply") } footer: {
                    Text("Review the fixed test prompt before sending. Your provider may charge for the reply.")
                }
                Section("Connection settings") {
                    Button { withAnimation(motion.selection) { editing = true } } label: {
                        Label("Edit provider", systemImage: "slider.horizontal.3")
                    }
                    Button("Remove provider", role: .destructive) { withAnimation(motion.selection) { deleting = true } }
                }
            }.folioForm()
            .sheet(isPresented:$editing) { ProviderEditor(existing:p,nim:false).environmentObject(studio) }
            .sheet(isPresented:$selecting) { NavigationStack { ModelList(fixed:id, showManual: studio.discoveryNotes[id] != nil || p.models.isEmpty) { selecting = false }.navigationTitle("Choose model").navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement:.cancellationAction) { Button("Close") { selecting = false } } } }.presentationDragIndicator(.visible) }
        } else {
            ContentUnavailableView("Provider removed", systemImage: "server.rack", description: Text("Go back to Providers to choose another connection.")).canvas()
        } }.navigationTitle(studio.provider(id)?.name ?? "Provider").navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Remove this provider and its key?",isPresented:$deleting,titleVisibility:.visible) { Button("Remove provider",role:.destructive) { do { try studio.deleteProvider(id); dismiss() } catch { self.error = error.localizedDescription } }; Button("Cancel",role:.cancel) {} } message:{ Text("Saved conversations remain readable. Permuse will not send them to another provider.") }
        .alert("Could not remove provider",isPresented:Binding(get:{error != nil},set:{if !$0 {error = nil}})) { Button("OK") { error = nil } } message:{ Text(error ?? "") }
    }
}
/// A confirmed test belongs to the displayed provider and model, never the active chat.
private struct ProviderReplyCheck: View {
    @EnvironmentObject private var studio: Studio
    let provider: Provider
    let model: String
    @State private var reviewing = false
    @State private var reviewingVision = false
    @State private var task: Task<Void, Never>?
    @State private var result: String?
    @State private var checkSummary: Studio.SetupCheckSummary?
    @State private var replyFailed = false
    @State private var visionAttempted: Bool?

    private var catalogState: (icon: String, text: String, tint: Color) {
        if let note = studio.discoveryNotes[provider.id], !note.isEmpty {
            return ("exclamationmark.circle.fill", "Catalog issue", Ink.warning)
        }
        if !provider.models.isEmpty {
            return ("checkmark.circle.fill", provider.models.count.formatted() + " models listed", Ink.success)
        }
        if studio.checkedThisSession.contains(provider.id) {
            return ("minus.circle", "Manual model ID", Ink.muted)
        }
        return ("circle", "Not checked yet", Ink.muted)
    }

    private func diagnosticRow(_ label: String, icon: String, status: String, tint: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.subheadline).foregroundStyle(tint).frame(width: 18)
            Text(label).font(.subheadline).foregroundStyle(Ink.paper)
            Spacer(minLength: 8)
            Text(status).font(.caption.weight(.medium)).foregroundStyle(tint).lineLimit(1)
        }
        .padding(.vertical, 4)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 2) {
                let cat = catalogState
                diagnosticRow("Endpoint & key", icon: cat.icon, status: cat.text, tint: cat.tint)
                if let checkSummary {
                    diagnosticRow("Chat reply", icon: "checkmark.circle.fill", status: checkSummary.elapsedMs.formatted() + " ms", tint: Ink.success)
                    let streamStatus = !checkSummary.streamingEnabled ? "Disabled" : (checkSummary.streamedChunks > 0 ? checkSummary.streamedChunks.formatted() + " chunks" : "Single response")
                    let streamTint = checkSummary.streamingEnabled && checkSummary.streamedChunks > 0 ? Ink.success : Ink.muted
                    diagnosticRow("Streaming", icon: checkSummary.streamedChunks > 0 ? "checkmark.circle.fill" : "minus.circle", status: streamStatus, tint: streamTint)
                } else if replyFailed {
                    diagnosticRow("Chat reply", icon: "xmark.circle.fill", status: "Failed", tint: Ink.error)
                    diagnosticRow("Streaming", icon: "minus.circle", status: provider.stream ? "Pending" : "Disabled", tint: Ink.muted)
                } else {
                    diagnosticRow("Chat reply", icon: "circle", status: "Optional test", tint: Ink.muted)
                    diagnosticRow("Streaming", icon: "circle", status: provider.stream ? "Enabled" : "Disabled", tint: Ink.muted)
                }
                if visionAttempted == true {
                    diagnosticRow("Image input", icon: "checkmark.circle.fill", status: "Confirmed", tint: Ink.success)
                } else if visionAttempted == false {
                    diagnosticRow("Image input", icon: "exclamationmark.circle", status: "Unconfirmed", tint: Ink.warning)
                } else if provider.supportsImages(model) == false {
                    diagnosticRow("Image input", icon: "xmark.circle", status: "Text-only", tint: Ink.muted)
                } else if provider.supportsImages(model) == true {
                    diagnosticRow("Image input", icon: "photo", status: "Supported · test available", tint: Ink.muted)
                } else {
                    diagnosticRow("Image input", icon: "circle", status: "Optional test", tint: Ink.muted)
                }
            }
            .padding(.vertical, 8)
            .accessibilityIdentifier("providerDiagnosticSummary")
            Divider().overlay(Ink.line)
            Button { reviewing = true } label: {
                Label("Review test prompt", systemImage: "bubble.left")
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            }
            .disabled(task != nil).accessibilityIdentifier("reviewSetupReply")
            .alert("Send a test prompt?", isPresented: $reviewing) {
                Button("Cancel", role: .cancel) {}
                Button("Send test") { sendConfirmedTest() }
            } message: {
                Text("Destination: \(provider.base)\nModel: \(model)\n\nPrompt: “\(ProviderSetupDiagnostic.testPrompt)”\n\nYour provider may charge for this request. No chat history, instructions or attachments are included.")
            }
            Divider().overlay(Ink.line)
            Button { reviewingVision = true } label: {
                Label("Test image input", systemImage: "photo")
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            }
            .disabled(task != nil).accessibilityIdentifier("reviewVisionTest")
            .alert("Send a generated test image?", isPresented: $reviewingVision) {
                Button("Cancel", role: .cancel) {}
                Button("Send image test") { sendConfirmedTest(vision: true) }
            } message: {
                Text("Destination: \(provider.base)\nModel: \(model)\nPhoto API: \(provider.photoAPI)\n\nPrompt: “\(VisionProbe.prompt)”\n\nOne random number image, no personal photos or chat history. Your provider may charge for this request.")
            }
            if task != nil {
                ProgressView("Waiting for test reply…").padding(.vertical, 8)
            }
            if let result {
                Text(verbatim: result).font(.subheadline).foregroundStyle(Ink.paper)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 10).accessibilityIdentifier("setupReplyResult")
            }
        }
        .buttonStyle(.borderless)
        .listRowBackground(Ink.surface)
        .onDisappear { task?.cancel(); task = nil }
    }

    private func sendConfirmedTest(vision: Bool = false) {
        guard task == nil else { return }
        guard let current = studio.provider(provider.id), current.base == provider.base, current.selected == model else {
            result = "The connection changed. Review the destination and model again."
            return
        }
        result = nil
        task = Task { @MainActor in
            defer { task = nil }
            do {
                if vision {
                    let probe = try await studio.diagnoseVision(provider: provider.id, model: model)
                    guard !Task.isCancelled else { return }
                    studio.recordVisionCheck(provider: provider.id, model: model, supported: probe.matched)
                    visionAttempted = probe.matched
                    let sizeLabel = ByteCountFormatter.string(fromByteCount: Int64(probe.imageBytes), countStyle: .file)
                    if probe.matched {
                        result = "The model read the four digits correctly (sent " + probe.mime + ", " + sizeLabel + ")."
                    } else {
                        let snippet = probe.replyPreview.isEmpty ? "Empty reply." : "Model replied: \"" + probe.replyPreview + "\""
                        let guide = provider.responsesForPhotos == true
                            ? "Check that this provider accepts photos through /responses."
                            : "If your provider supports /responses, try Use Responses API for photos in Edit provider."
                        result = "Image input unconfirmed via \(provider.photoAPI) (sent \(probe.mime), \(sizeLabel)). \(snippet) \(guide)"
                    }
                } else {
                    let summary = try await studio.diagnoseSetupReply(provider: provider.id, model: model)
                    guard !Task.isCancelled else { return }
                    checkSummary = summary
                    replyFailed = false
                    result = "Test reply received in " + summary.elapsedMs.formatted() + " ms."
                }
            } catch let error as LocalFailure {
                if vision { visionAttempted = false }
                result = error.localizedDescription
            } catch let error as RequestPolicy.Offline {
                if vision { visionAttempted = false }
                result = error.localizedDescription
            } catch {
                guard !Task.isCancelled else { return }
                if vision { visionAttempted = false }
                if !vision { replyFailed = true; checkSummary = nil }
                result = ProviderSetupDiagnostic.message(for: error, operation: .reply, includesImages: vision,
                                                         responsesForPhotos: vision && provider.responsesForPhotos == true)
            }
        }
    }
}

struct ModelList: View {
    let fixed: UUID?; let done: () -> Void
    private let copyingFrom: UUID?
    @State private var preferVision = false
    @EnvironmentObject var studio:Studio
    @State private var selected: UUID?
    @State private var search = ""
    @State private var manual = ""
    @State private var error: String?
    @State private var manualOpen = false
    @AppMotion private var motion
    @FocusState private var manualFocused: Bool
    init(fixed: UUID?, showManual: Bool = false, copyingFrom: UUID? = nil, done: @escaping () -> Void) {
        self.fixed = fixed; self.done = done; self.copyingFrom = copyingFrom
        _selected = State(initialValue: fixed); _manualOpen = State(initialValue: showManual)
    }
    var body: some View {
        let current = selected ?? fixed ?? studio.library.chosen ?? studio.library.providers.first?.id
        List {
            if fixed == nil && !studio.library.providers.isEmpty {
                Section("Provider") {
                    Picker("Provider", selection: Binding<UUID?>(get: { current }, set: { next in
                        withAnimation(motion.selection) { selected = next; search = ""; manual = "" }
                    })) {
                        ForEach(studio.library.providers) { p in Text(p.name).tag(Optional(p.id)) }
                    }
                }
            }
            if let p = studio.provider(current) {
                let scanning = studio.scanning.contains(p.id)
                let filterVision = preferVision || (fixed == nil && studio.hasDraftImages)
                let matches = matchingModels(in: p, forPhotos: filterVision)
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Ink.muted).accessibilityHidden(true)
                        TextField("Search models", text: $search).textInputAutocapitalization(.never)
                            .autocorrectionDisabled().accessibilityIdentifier("searchModels")
                    }
                    if fixed == nil && studio.hasDraftImages {
                        Label("Image input first. Unconfirmed models can still be tried.", systemImage: "photo")
                            .font(.footnote).foregroundStyle(Ink.muted)
                    } else {
                        Toggle("Hide text-only models", isOn: $preferVision)
                            .accessibilityIdentifier("prioritize-vision")
                    }
                    if scanning || studio.discoveryNotes[p.id] != nil {
                        ProviderCatalogStatus(provider: p, scanning: scanning, note: studio.discoveryNotes[p.id])
                    }
                    DisclosureGroup(isExpanded: $manualOpen) {
                        TextField("Exact model ID", text: $manual).textInputAutocapitalization(.never)
                            .autocorrectionDisabled().focused($manualFocused).submitLabel(.done)
                            .onSubmit { manualFocused = false }.accessibilityIdentifier("manualID")
                        Button("Use manual ID") { choose(manual, p.id, true) }
                            .disabled(manual.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityIdentifier("useManual")
                    } label: { Label("Enter model ID manually", systemImage: "keyboard") }
                } header: { Text("Catalog · \(p.name)") } footer: {
                    if copyingFrom != nil {
                        Text("Choosing a model copies the draft and attachments to a new chat. Previous messages stay here. Nothing is sent.")
                    } else {
                        Text(fixed == nil ? "Sets the model for a new chat or this unsent draft." : "Sets the default for new chats. Current chats keep their original model.")
                    }
                }
                Section {
                    if matches.isEmpty && !(scanning && p.models.isEmpty) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(p.models.isEmpty ? "No cached models" : "No matching models").font(.headline).foregroundStyle(Ink.paper)
                            Text(p.models.isEmpty ? "Enter a chat model ID above, or refresh the catalog in this provider’s settings." : "Try a different name or part of a model ID.").font(.subheadline).foregroundStyle(Ink.muted)
                        }.fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(matches, id: \.self) { model in modelRow(model, provider: p) }
                } header: {
                    if !matches.isEmpty { Text(search.isEmpty ? "Available models · \(matches.count)" : "Matches · \(matches.count)") }
                } footer: { Text("Star models to keep them at the top. Image support and context size appear when the catalog supplies them. Providers can also list models without text chat completions.") }
            } else {
                ContentUnavailableView(studio.library.providers.isEmpty ? "No providers yet" : "Provider unavailable", systemImage: "server.rack",
                                       description: Text("Open Providers to add or check a connection."))
            }
        }.folioForm()
        .alert("Check model ID", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func matchingModels(in provider: Provider, forPhotos: Bool) -> [String] {
        let list = provider.models.filter { ModelName.matches($0, query: search) }
        guard forPhotos else { return list }
        // Preserve favorite ordering within each group. An absent modality
        // list is common, so it cannot be treated as a rejection.
        return list.filter { provider.supportsImages($0) == true } +
               list.filter { provider.supportsImages($0) == nil }
    }

    private func modelRow(_ model: String, provider p: Provider) -> some View {
        let chosen = model == p.selected
        let favorite = p.favorites?.contains(model) == true
        return HStack(spacing: 8) {
            Button { choose(model, p.id, false) } label: {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: chosen ? "checkmark.circle.fill" : "circle").foregroundStyle(chosen ? Ink.accent : Ink.muted).accessibilityHidden(true).padding(.top, 2)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(verbatim: ModelName.display(model)).font(.body.weight(chosen ? .semibold : .regular)).foregroundStyle(Ink.paper)
                        Text(verbatim: model).font(.system(.footnote, design: .monospaced)).foregroundStyle(Ink.muted)
                        if p.manual.contains(model) { Text("Manual ID").font(.footnote.weight(.medium)).foregroundStyle(Ink.muted) }
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 12) { capabilityLabels(p, model) }
                            VStack(alignment: .leading, spacing: 4) { capabilityLabels(p, model) }
                        }.font(.caption).foregroundStyle(Ink.muted)
                    }
                }
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(Press()).accessibilityAddTraits(chosen ? .isSelected : []).accessibilityIdentifier("model-\(model)")
            Button {
                withAnimation(motion.selection) {
                    studio.toggleFavorite(model, provider: p.id)
                }
            } label: {
                Image(systemName: favorite ? "star.fill" : "star")
                    .foregroundStyle(favorite ? Ink.accent : Ink.muted)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(Press())
            .accessibilityLabel(favorite ? "Remove \(ModelName.display(model)) from favorites" : "Add \(ModelName.display(model)) to favorites")
            .accessibilityValue(favorite ? "Favorite" : "Not favorite")
            .accessibilityIdentifier("favorite-model-\(model)")
        }
        .listRowBackground(chosen ? Ink.raised : Ink.surface)
    }
    @ViewBuilder
    private func capabilityLabels(_ provider: Provider, _ model: String) -> some View {
        Label(imageCapability(provider, model), systemImage: "photo")
            .accessibilityIdentifier("imageCapability-\(model)")
        Label(contextCapability(provider, model), systemImage: "text.alignleft")
            .accessibilityIdentifier("contextCapability-\(model)")
    }
    private func imageCapability(_ provider: Provider, _ model: String) -> String {
        switch provider.supportsImages(model) {
        case .some(true): return "Images supported"
        case .some(false): return "No image input"
        case .none: return "Image support unknown"
        }
    }
    private func contextCapability(_ provider: Provider, _ model: String) -> String {
        guard let count = provider.contextWindow(model) else { return "Context window unknown" }
        return "\(count.formatted()) context tokens"
    }
    private func choose(_ value: String, _ id: UUID, _ isManual: Bool) {
        do {
            if let copyingFrom {
                try studio.copyPhotoDraft(from: copyingFrom, provider: id, model: value, manual: isManual)
            } else {
                try studio.useModel(value, provider: id, manual: isManual, updateDraftRoute: fixed == nil)
            }
            withAnimation(motion.selection) { done() }
        } catch { self.error = error.localizedDescription }
    }
}
