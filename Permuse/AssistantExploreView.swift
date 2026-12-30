import SwiftUI

/// Directory entries share a reading column. Decorative marks yield their space to large type.
struct AssistantToolEntry: View {
    let title: String
    let detail: String
    let icon: String
    var command: String? = nil
    @Environment(\.dynamicTypeSize) private var type

    init(title: String, detail: String, icon: String, command: String? = nil) {
        self.title = title
        self.detail = detail
        self.icon = icon
        self.command = command
    }

    var body: some View {
        HStack(alignment: .center, spacing: Space.md) {
            if !type.isAccessibilitySize { ToolSymbol(name: icon) }
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(verbatim: title).font(.body.weight(.semibold)).foregroundStyle(Ink.paper)
                Text(verbatim: detail).font(.subheadline).foregroundStyle(Ink.muted)
                if let command {
                    Text(verbatim: command).font(.caption.monospaced()).foregroundStyle(Ink.muted)
                }
            }.fixedSize(horizontal: false, vertical: true)
        }.padding(.vertical, Space.xs).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .multilineTextAlignment(.leading)
    }
}

struct AssistantToolNote: View {
    let text: String
    let icon: String
    init(_ text: String, icon: String = "info.circle") { self.text = text; self.icon = icon }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon).foregroundStyle(Ink.accent).accessibilityHidden(true)
            Text(verbatim: text).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
        }.font(.callout).accessibilityElement(children: .combine)
    }
}

struct AssistantExploreView: View {
    @EnvironmentObject private var studio: Studio
    @State private var query = ""
    @AppStorage("explore.pins") private var savedPins = ""
    @Environment(\.dynamicTypeSize) private var type

    private let localID = "local-ai"
    private var pinned: Set<String> { Set(savedPins.split(separator: ",").map(String.init)) }
    private func pin(_ id: String) -> Binding<Bool> {
        Binding(get: { pinned.contains(id) }, set: { enabled in
            var ids = pinned
            if enabled { ids.insert(id) } else { ids.remove(id) }
            savedPins = ids.sorted().joined(separator: ",")
        })
    }

    private var pinMenu: some View {
        Menu {
            Section("Pin to the top") {
                ForEach(AssistantDestination.allCases) { item in
                    Toggle(item.title, isOn: pin(item.rawValue))
                }
                Toggle("On-device AI & Workflows", isOn: pin(localID))
            }
        } label: { Label("Pin tools", systemImage: pinned.isEmpty ? "pin" : "pin.fill") }
        .menuActionDismissBehavior(.disabled)
        .accessibilityIdentifier("explore-pins")
    }

    var body: some View {
        NavigationStack {
            List {
                if query.isEmpty {
                    let favorites = AssistantDestination.allCases.filter { pinned.contains($0.rawValue) }
                    if !favorites.isEmpty || pinned.contains(localID) {
                        Section("Pinned") {
                            rows(favorites)
                            if pinned.contains(localID) { localTools }
                        }.listRowBackground(Ink.surface)
                    }
                    if ![AssistantDestination.canvas, .web, .voice, .images].allSatisfy({ pinned.contains($0.rawValue) }) {
                        Section {
                            featuredTools
                                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                        }
                    }
                    if !pinned.contains(localID) {
                        Section("On this iPhone") { localTools }.listRowBackground(Ink.surface)
                    }
                    group("Customize", [.skills, .plugins])
                    group("Review", [.preview, .capabilities])
                } else {
                    let matches = AssistantDestination.allCases.filter { ($0.title + " " + $0.detail + " " + $0.command).localizedCaseInsensitiveContains(query) }
                    let showsLocal = "On-device AI offline Apple Intelligence AI Workflows research summarize translate document".localizedCaseInsensitiveContains(query)
                    if showsLocal { localTools }
                    if matches.isEmpty && !showsLocal {
                        ContentUnavailableView.search(text: query).listRowBackground(Color.clear)
                        Button("Clear search") { query = "" }
                    } else if !matches.isEmpty { Section("Search results") { rows(matches) } }
                }
            }.folioForm().navigationTitle("Explore").navigationBarTitleDisplayMode(.large)
                .toolbar { ToolbarItem(placement: .topBarTrailing) { pinMenu } }
                .searchable(text:$query,prompt:"Search tools and commands")
        }
    }

    @ViewBuilder private func group(_ heading: String, _ items: [AssistantDestination]) -> some View {
        let remaining = items.filter { !pinned.contains($0.rawValue) }
        if !remaining.isEmpty {
            Section(heading) { rows(remaining) }.listRowBackground(Ink.surface)
        }
    }

    // Give the two creative tools room for context. The shorter actions can
    // share a row until the user's text size needs the whole reading column.
    private var featuredTools: some View {
        let paired = [AssistantDestination.web, .voice].filter { !pinned.contains($0.rawValue) }
        let compact = type < .xxLarge && paired.count == 2
        let layout = compact ? AnyLayout(HStackLayout(alignment: .top, spacing: Space.sm))
                             : AnyLayout(VStackLayout(spacing: Space.sm))
        return VStack(spacing: Space.sm) {
            if !pinned.contains(AssistantDestination.canvas.rawValue) {
                featured(.canvas, detail: studio.draft.isEmpty ? "Draft and revise a paragraph." : "Continue your chat draft.").revealItem(0)
            }
            if !paired.isEmpty {
                layout {
                    ForEach(paired) { item in
                        featured(item, detail: item == .web ? "Find sources" : "Talk hands-free", compact: compact)
                    }
                }
                .fixedSize(horizontal: false, vertical: true).revealItem(1)
            }
            if !pinned.contains(AssistantDestination.images.rawValue) {
                featured(.images, detail: AssistantDestination.images.detail).revealItem(2)
            }
        }
    }

    private func featured(_ item: AssistantDestination, detail: String, compact: Bool = false) -> some View {
        let title = compact ? (item == .web ? "Web" : "Voice") : item.title
        return Button { studio.showAssistant(item) } label: {
            HStack(alignment: .top, spacing: Space.sm) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    HStack(spacing: Space.xs) {
                        Text(title).font(.headline)
                        Spacer(minLength: 0)
                        if !type.isAccessibilitySize && item != .images {
                            Image(systemName: item.icon).font(.title3.weight(.medium))
                                .foregroundStyle(Ink.accent).accessibilityHidden(true)
                        }
                    }
                    Text(detail).font(.subheadline).foregroundStyle(Ink.muted)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                if !type.isAccessibilitySize && item == .images {
                    Image("Lunar").resizable().scaledToFill().frame(width: 72, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(Ink.paper).multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: 48, maxHeight: compact ? .infinity : nil, alignment: .topLeading)
            .padding(Space.md).panel(item == .canvas ? Ink.raised : Ink.surface, radius: 20)
        }
        .buttonStyle(Press())
        .accessibilityLabel(item.title).accessibilityHint(detail)
        .accessibilityIdentifier("explore-" + item.rawValue)
        .contextMenu { toolMenu(item) }
    }

    private var localTools: some View {
        NavigationLink {
            LocalIntelligenceView()
        } label: {
            AssistantToolEntry(title: "On-device AI & Workflows", detail: "Ask offline or build a step-by-step workflow.", icon: "cpu")
        }.accessibilityIdentifier("explore-local-ai")
            .contextMenu { pinAction(localID) }
    }

    private func rows(_ items: [AssistantDestination]) -> some View {
        ForEach(items) { item in
            Button { studio.showAssistant(item) } label: {
                AssistantToolEntry(title: item.title, detail: item.detail, icon: item.icon, command: query.isEmpty ? nil : item.command)
            }
            .accessibilityIdentifier("explore-" + item.rawValue)
            .contextMenu { toolMenu(item) }
        }
    }

    @ViewBuilder private func toolMenu(_ item: AssistantDestination) -> some View {
        pinAction(item.rawValue)
        Text("Chat command \(item.command)")
    }

    private func pinAction(_ id: String) -> some View {
        let value = pin(id)
        return Button(value.wrappedValue ? "Unpin" : "Pin to top", systemImage: value.wrappedValue ? "pin.slash" : "pin") {
            value.wrappedValue.toggle()
        }
    }
}

struct AssistantToolSheet: View {
    let item: AssistantDestination
    @EnvironmentObject private var studio: Studio
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Group {
                if studio.locked || studio.library.lastThread != studio.thread?.id {
                    ContentUnavailableView("Conversation unavailable",systemImage:"lock",description:Text("Open an unlocked chat and try again."))
                } else {
                    switch item {
                    case .skills: AssistantSkillsView()
                    case .plugins: PluginsView()
                    case .voice: LiveVoiceView()
                    case .web: AssistantWebView()
                    case .canvas: AssistantCanvasView()
                    case .preview: AssistantSendPreview()
                    case .capabilities: AssistantCapabilitiesView()
                    case .images: Button("Open Images") { dismiss(); studio.tab = .images }
                    }
                }
            }.toolbar { ToolbarItem(placement:.cancellationAction) { Button("Close") { dismiss() }.accessibilityIdentifier("close-assistant-tool") } }
        }.presentationDragIndicator(.visible)
    }
}

private struct AssistantCapabilitiesView: View {
    @EnvironmentObject private var studio: Studio
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        List {
            Section("Current chat") {
                LabeledContent("Provider",value:studio.routeProvider?.name ?? "Not connected")
                LabeledContent("Model",value:studio.routeModel ?? "Not selected")
                if let p = studio.routeProvider { LabeledContent("Destination",value:p.host); LabeledContent("Original files",value:p.fileParts == true ? "Enabled for this provider" : "Off") }
                Text("Photos require a model with vision. A model appearing in the catalog does not guarantee that it supports every action.").font(.footnote)
            }
            Section {
                ForEach(OfflineCommand.Tool.allCases, id: \.rawValue) { tool in
                    Button {
                        guard studio.draft.isEmpty, !studio.locked, studio.pendingPhotoImports.isEmpty else { return }
                        studio.composerText = tool.example
                        studio.tab = .chat
                        dismiss()
                    } label: {
                        HStack(spacing: 10) {
                            Text(verbatim: tool.example).font(.callout.monospaced()).multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up.left").font(.footnote.weight(.medium))
                        }.frame(minHeight: 44)
                    }
                    .disabled(!studio.draft.isEmpty || !studio.pendingPhotoImports.isEmpty)
                    .accessibilityHint("Inserts this example into an empty draft for review.")
                    .accessibilityIdentifier("command-example-" + tool.rawValue)
                }
            } header: { Text("Offline commands") } footer: {
                Text(studio.draft.isEmpty ? "Tap an example to try it in chat. The chip button runs it on your iPhone. /local requires Apple Intelligence." : "Your draft is safe. Start a new chat or clear the text to try an example. /local requires Apple Intelligence.")
            }
            Section("On this iPhone") {
                Text("Live location and weather can be included automatically when you ask local questions. Manage skills and memory, run the calculator and converters, edit your canvas, or search imported documents without a provider.")
                NavigationLink("Device permissions") { DeviceAccessView() }
            }
            Section("Uses a connection") {
                Label("Chat, skills-assisted replies and voice turns use your chosen chat model.",systemImage:"bubble.left")
                Label("Image generation and edits use the provider and image model you choose in Images.",systemImage:"photo")
                Label("Web search needs a Responses API model with the web search tool.",systemImage:"globe")
                Label("Remote plugins need a compatible HTTPS MCP server. Its login is separate from your AI provider key.",systemImage:"network")
                Text("Permuse uses API access. A ChatGPT app subscription does not supply an API key or include API usage.").font(.footnote)
            }
        }.folioForm().navigationTitle("Capabilities").navigationBarTitleDisplayMode(.inline)
    }
}

private struct AssistantSendPreview: View {
    @EnvironmentObject private var studio: Studio
    @State private var reviewed: Studio.ReviewedSend?
    @State private var confirmed = false
    @State private var issue: String?
    @AppStorage("chat.replyReserve") private var reserve = 1024
    @AppStorage("chat.contextWindows") private var limits = Data()
    var body: some View {
        Form {
            Section {
                if let provider = studio.routeProvider {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text(verbatim: provider.name).font(.headline)
                        Text(verbatim: studio.routeModel ?? "No model selected").font(.subheadline)
                        Text(verbatim: provider.host).font(.footnote.monospaced()).foregroundStyle(Ink.muted)
                    }.textSelection(.enabled)
                    DisclosureGroup("Full endpoint") {
                        Text(verbatim: provider.base).font(.footnote.monospaced()).textSelection(.enabled)
                    }
                } else { Text("Choose a provider in chat.") }
            } header: { Text("Destination") } footer: { Text("Review the selection, then confirm before sending. Preparing the review is local.") }
            let instructions = studio.turnInstructions
            requestSizeSection(instructions: instructions)
            if !instructions.isEmpty { Section("Instructions, skill and memory") {
                Toggle("Include instructions this time",isOn:$studio.includeInstructions)
                Text(verbatim:instructions).font(.footnote).textSelection(.enabled)
            } }
            Section {
                let covered = studio.activeContextSummary?.sourceIDs ?? []
                ForEach(studio.completeHistory) { entry in
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle(isOn: Binding(get: { !studio.excludedTurnIDs.contains(entry.id) }, set: { included in
                            if included { studio.excludedTurnIDs.remove(entry.id) } else { studio.excludedTurnIDs.insert(entry.id) }
                        })) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.role == .user ? "You" : "Assistant").font(.caption.weight(.semibold)).foregroundStyle(Ink.muted)
                                if covered.contains(entry.id) {
                                    Text("Replaced by summary for this send").font(.caption).foregroundStyle(Ink.accent)
                                }
                                Text(verbatim: entry.text).font(.subheadline)
                                if !entry.photoIDs.isEmpty {
                                    let title = entry.photoIDs.count == 1 ? "Includes 1 photo" : "Includes " + String(entry.photoIDs.count) + " photos"
                                    Label(title, systemImage: "photo.on.rectangle").font(.caption)
                                }
                                if let file = entry.upload { Label(file.name, systemImage: "doc").font(.caption) }
                            }
                        }.disabled(covered.contains(entry.id))
                        if !entry.photoIDs.isEmpty {
                            MessagePhotoStrip(ids: entry.photoIDs).padding(.leading, 34)
                        }
                    }
                }
                if studio.completeHistory.isEmpty { AssistantToolNote("No earlier messages.", icon: "bubble.left") }
            } header: { Text("Earlier messages") } footer: {
                Text("Uncheck a message to omit it and its attachments from the next send only. The transcript on this phone stays intact.")
            }
            Section("Your next message") {
                TextField("Edit your draft",text:$studio.draft,axis:.vertical).lineLimit(2...12)
                DraftPhotoStrip(photos: $studio.draftPhotos)
                if let file = studio.uploadDraft { Button("Remove " + file.name,role:.destructive) { studio.uploadDraft = nil } }
            }
        }.folioForm().navigationTitle("Send preview").navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                if let issue { Text(verbatim: issue).font(.footnote).foregroundStyle(Ink.ember) }
                Text("No automatic location or weather will be added.").font(.footnote).foregroundStyle(Ink.muted)
                Button {
                    do { reviewed = try studio.prepareReviewedSend(); issue = nil }
                    catch { issue = error.localizedDescription }
                } label: {
                    ActionLabel(title: "Review exact request", icon: "arrow.right", filled: true)
                }.buttonStyle(Press()).disabled(!studio.canSend).accessibilityIdentifier("review-exact-request")
            }.padding(16).background(Ink.canvas)
        }
        .sheet(item: $reviewed, onDismiss: {
            // Only a deliberate confirmation returns to the transcript. Back
            // and swipe dismissal keep the current exclusions open for editing.
            guard confirmed else { return }
            confirmed = false
            studio.tab = .chat
            studio.assistantSheet = nil
        }) { request in
            NavigationStack {
                List {
                    ReviewedDestination(request: request)
                    ForEach(request.turns.indices, id: \.self) { index in
                        let turn = request.turns[index]
                        Section(request.reviewTitle(at: index)) {
                            if !turn.content.isEmpty { Text(verbatim: turn.content).textSelection(.enabled) }
                            ForEach(turn.images.indices, id: \.self) { n in
                                RequestPhotoRow(data: turn.images[n], name: "Photo \(n + 1)", compact: true)
                            }
                            if let photo = turn.imageUpload {
                                RequestPhotoRow(data: photo.data, name: photo.name, original: true, compact: true)
                            } else if let file = turn.file {
                                LabeledContent(file.name, value: file.data.count.formatted() + " bytes")
                            }
                        }
                    }
                }.folioForm().navigationTitle("Confirm request").navigationBarTitleDisplayMode(.inline)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Your provider may charge for this request.").font(.footnote).foregroundStyle(Ink.muted)
                        Button {
                            guard !confirmed else { return }
                            confirmed = true
                            studio.send(reviewed: request)
                            reviewed = nil
                        } label: {
                            ActionLabel(title: request.reviewAction, icon: "arrow.up", filled: true)
                        }.buttonStyle(Press()).disabled(confirmed).accessibilityIdentifier("confirm-reviewed-send")
                    }.padding(16).background(Ink.canvas)
                }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Back") { reviewed = nil } } }
            }
        }.onChange(of: studio.privacyEpoch) { _, _ in reviewed = nil }
    }

    private func requestSizeSection(instructions: String) -> some View {
        let included = studio.includedHistory
        let size = ChatInputSize(instructions: studio.includeInstructions ? instructions : "", history: included,
                                 question: studio.draft.trimmingCharacters(in: .whitespacesAndNewlines))
        let window = studio.routeModel.flatMap { model in
            studio.routeProvider.flatMap { ContextWindowSettings.limit(provider: $0, model: model, data: limits) }
        }
        let plan = ContextPlan(history: included, instructions: studio.includeInstructions ? instructions : "", draft: studio.draft, window: window, reserve: reserve, model: studio.routeModel)
        let estimate = plan.estimated
        let hasMedia = !studio.draftPhotos.isEmpty || studio.uploadDraft != nil || included.contains { !$0.photoIDs.isEmpty || $0.upload != nil }
        return Section {
            if let remaining = plan.remaining {
                LabeledContent("Estimated space left after reserve", value: max(0, remaining).formatted() + " tokens")
                    .font(.headline).foregroundStyle(remaining < 0 ? Ink.warning : Ink.paper)
            }
            if let provider = studio.routeProvider, let model = studio.routeModel, provider.contextWindow(model) == nil {
                ManualContextWindow(provider: provider, model: model, limits: $limits).id(provider.id.uuidString + model)
            } else {
                LabeledContent("Reported context window", value: window.map { $0.formatted() + " tokens" } ?? "Unknown")
            }
            LabeledContent("Estimated text input", value: "About " + estimate.formatted() + " tokens")
            if let family = plan.modelFamily {
                LabeledContent("Estimator profile", value: family)
            }
            Stepper("Reply reserve: \(reserve) tokens", value: $reserve, in: 256...8192, step: 256)
            if let fraction = plan.fractionUsed {
                LabeledContent("Context including reserve", value: fraction.formatted(.percent.precision(.fractionLength(0...1))))
                ProgressView(value: fraction)
            }
            if let summary = studio.activeContextSummary {
                DisclosureGroup("Summary for this send") {
                    Text(verbatim: summary.reference.text).font(.subheadline).textSelection(.enabled)
                }
                Button("Undo summary") { studio.undoContextSummary() }.accessibilityIdentifier("undo-context-summary")
            } else if included.filter({ $0.role == .user }).count >= 2, let thread = studio.thread {
                CompressionReview(history: included, threadID: thread.id, epoch: studio.privacyEpoch)
            }
            if hasMedia {
                let originals = included.filter { $0.upload.map { UploadContent.imageType($0.mime) != nil || UploadContent.looksLikeRasterImage(mime: $0.mime, filename: $0.name) } == true }.count
                let current = studio.draftPhotos.count + (studio.uploadDraft.map { UploadContent.imageType(mime: $0.mime, data: $0.data, filename: $0.name) != nil || UploadContent.looksLikeRasterImage(mime: $0.mime, filename: $0.name) } == true ? 1 : 0)
                let photoCount = current + originals + included.reduce(0) { $0 + $1.photoIDs.count }
                Text("\(photoCount) photo\(photoCount == 1 ? "" : "s") included. Token estimates exclude photos and files.")
            }
            if let window, estimate + reserve > window {
                let dropCount = plan.omittedWhenOverBudget.count
                let detail = dropCount > 0
                    ? "Omit the earliest " + dropCount.formatted() + " message" + (dropCount == 1 ? "" : "s") + " or shorten your draft to fit within " + window.formatted() + " tokens."
                    : "Estimated text and reply reserve exceed the context window. Omit earlier messages or shorten your draft."
                Label(detail, systemImage: "exclamationmark.triangle")
            }
            let originals = included.count - (studio.activeContextSummary == nil ? 0 : 1)
            LabeledContent("Earlier messages omitted", value: (studio.completeHistory.count - originals).formatted())
            LabeledContent("Earlier messages included", value: originals.formatted())
            LabeledContent("Selected text", value: size.bytes.formatted() + " bytes")
            if size.tooLarge { Label("Above the 1 MB text limit", systemImage: "exclamationmark.circle").foregroundStyle(Ink.accent) }
            if studio.activeContextSummary == nil && studio.completeHistory.filter({ $0.role == .user }).count > 3 {
                Button("Keep only the last 3 exchanges") { studio.keepRecentExchanges(3) }
            }
        } header: { Text("Request size") } footer: {
            Text("Estimates adapt to script, punctuation, and model family while adding per-message framing overhead. Actual counts vary by tokenizer. Attachments and live lookups are excluded. The reserve leaves room for a reply without capping it. The separate 1 MB text limit still applies.")
        }
    }
}
