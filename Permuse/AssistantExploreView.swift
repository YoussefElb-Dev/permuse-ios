import SwiftUI

/// Directory entries share a reading column. Decorative marks yield their space to large type.
struct AssistantToolEntry: View {
    let title: String
    let detail: String
    let icon: String
    var command: String? = nil
    @Environment(\.dynamicTypeSize) private var type
    @AppMotion private var motion
    @ScaledMetric(relativeTo: .body) private var mark: CGFloat = 34

    init(title: String, detail: String, icon: String, command: String? = nil) {
        self.title = title
        self.detail = detail
        self.icon = icon
        self.command = command
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if !type.isAccessibilitySize {
                Image(systemName: icon).font(.body.weight(.medium)).foregroundStyle(Ink.accent)
                    .contentTransition(motion.glyph).animation(motion.feedback, value: icon)
                    .frame(width: mark, height: mark)
                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Ink.line, lineWidth: 0.6) }
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: title).font(.headline).foregroundStyle(Ink.paper)
                Text(verbatim: detail).font(.subheadline).foregroundStyle(Ink.muted)
                if let command { Text(verbatim: command).font(.caption.monospaced()).foregroundStyle(Ink.accent) }
            }.fixedSize(horizontal: false, vertical: true)
        }.padding(.vertical, 3).frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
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
    var body: some View {
        NavigationStack {
            List {
                if query.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Explore").font(.system(.largeTitle, design: .serif)).foregroundStyle(Ink.paper).accessibilityAddTraits(.isHeader)
                        Text("Pick a tool here, or type its /command in chat.").font(.subheadline).foregroundStyle(Ink.muted)
                    }.padding(.vertical, 4).listRowBackground(Color.clear).listRowSeparator(.hidden)
                    Section("Create & research") { rows([.canvas, .images, .web, .voice]) }
                    Section("Customize") { rows([.skills, .plugins]) }
                    Section("Review") { rows([.preview, .capabilities]) }
                } else {
                    let matches = AssistantDestination.allCases.filter { ($0.title + " " + $0.detail + " " + $0.command).localizedCaseInsensitiveContains(query) }
                    if matches.isEmpty {
                        ContentUnavailableView.search(text: query).listRowBackground(Color.clear)
                        Button("Clear search") { query = "" }
                    } else { Section("Search results") { rows(matches) } }
                }
            }.folioForm().navigationTitle("Explore").navigationBarTitleDisplayMode(.inline)
                .searchable(text:$query,prompt:"Search tools and commands")
        }
    }

    private func rows(_ items: [AssistantDestination]) -> some View {
        ForEach(items) { item in
            Button { studio.showAssistant(item) } label: {
                AssistantToolEntry(title: item.title, detail: item.detail, icon: item.icon, command: item.command)
            }.accessibilityIdentifier("explore-" + item.rawValue)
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
    var body: some View {
        List {
            Section("Current chat") {
                LabeledContent("Provider",value:studio.routeProvider?.name ?? "Not connected")
                LabeledContent("Model",value:studio.routeModel ?? "Not selected")
                if let p = studio.routeProvider { LabeledContent("Destination",value:p.host); LabeledContent("Original files",value:p.fileParts == true ? "Enabled for this provider" : "Off") }
                Text("Photos require a model with vision. A model appearing in the catalog does not guarantee that it supports every action.").font(.footnote)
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
    var body: some View {
        Form {
            Section {
                Text(studio.routeProvider?.base ?? "Choose a provider in chat.").font(.callout.monospaced()).textSelection(.enabled)
                Text(studio.routeModel ?? "No model selected").font(.subheadline).foregroundStyle(Ink.muted)
            } header: { Text("Destination") } footer: { Text("Review what the provider will receive. Nothing is sent from this screen.") }
            let instructions = studio.turnInstructions
            requestSizeSection(instructions: instructions)
            if !instructions.isEmpty { Section("Instructions, skill and memory") {
                Toggle("Include instructions this time",isOn:$studio.includeInstructions)
                Text(verbatim:instructions).font(.footnote).textSelection(.enabled)
            } }
            Section {
                ForEach(studio.completeHistory) { entry in
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle(isOn: Binding(get: { !studio.excludedTurnIDs.contains(entry.id) }, set: { included in
                            if included { studio.excludedTurnIDs.remove(entry.id) } else { studio.excludedTurnIDs.insert(entry.id) }
                        })) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.role == .user ? "You" : "Assistant").font(.caption.weight(.semibold)).foregroundStyle(Ink.muted)
                                Text(verbatim: entry.text).font(.subheadline)
                                if !entry.photoIDs.isEmpty {
                                    let title = entry.photoIDs.count == 1 ? "Includes 1 photo" : "Includes " + String(entry.photoIDs.count) + " photos"
                                    Label(title, systemImage: "photo.on.rectangle").font(.caption)
                                }
                                if let file = entry.upload { Label(file.name, systemImage: "doc").font(.caption) }
                            }
                        }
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
                if !studio.draftPhotos.isEmpty { DraftPhotoStrip(photos: $studio.draftPhotos) }
                if let file = studio.uploadDraft { Button("Remove " + file.name,role:.destructive) { studio.uploadDraft = nil } }
            }
        }.folioForm().navigationTitle("Send preview").navigationBarTitleDisplayMode(.inline)
    }

    private func requestSizeSection(instructions: String) -> some View {
        let included = studio.includedHistory
        let size = ChatInputSize(instructions: studio.includeInstructions ? instructions : "", history: included,
                                 question: studio.draft.trimmingCharacters(in: .whitespacesAndNewlines))
        return Section {
            LabeledContent("Earlier messages included", value: included.count.formatted())
            LabeledContent("Selected text", value: size.bytes.formatted() + " bytes")
            if size.tooLarge { Label("Above the 1 MB text limit", systemImage: "exclamationmark.circle").foregroundStyle(Ink.accent) }
            if studio.completeHistory.filter({ $0.role == .user }).count > 3 {
                Button("Keep only the last 3 exchanges") { studio.keepRecentExchanges(3) }
            }
        } header: { Text("Request size") } footer: {
            Text("Counts your draft, included messages and instructions. Attachments are separate. Your model may have a smaller limit. You can change the selection below.")
        }
    }
}
