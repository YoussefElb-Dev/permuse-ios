import SwiftUI

struct AssistantExploreView: View {
    @EnvironmentObject private var studio: Studio
    @State private var query = ""
    var body: some View {
        NavigationStack {
            List {
                if query.isEmpty {
                    Section { Text("Pick a tool here, or type its /command in chat.").font(.subheadline).foregroundStyle(.secondary) }
                }
                let items = AssistantDestination.allCases.filter { query.isEmpty || ($0.title + " " + $0.detail + " " + $0.command).localizedCaseInsensitiveContains(query) }
                ForEach(items) { item in
                    Button { studio.showAssistant(item) } label: {
                        HStack(spacing:14) {
                            Image(systemName:item.icon).font(.title3).foregroundStyle(Ink.accent).frame(width:34,height:44)
                            VStack(alignment:.leading,spacing:4) {
                                Text(item.title).font(.headline).foregroundStyle(Ink.paper)
                                Text(item.detail).font(.subheadline).foregroundStyle(Ink.muted)
                                Text(item.command).font(.caption.monospaced()).foregroundStyle(Ink.accent)
                            }.multilineTextAlignment(.leading)
                            Spacer(); Image(systemName:"chevron.right").font(.caption).foregroundStyle(Ink.muted)
                        }.padding(.vertical,4)
                    }.accessibilityIdentifier("explore-" + item.rawValue)
                }
                if items.isEmpty { ContentUnavailableView.search(text:query) }
            }.scrollContentBackground(.hidden).background(Ink.canvas).navigationTitle("Explore")
                .searchable(text:$query,prompt:"Search tools and commands")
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
                Text("Manage skills and memory, run the calculator and converters, edit your canvas, or search imported documents without a provider.")
                NavigationLink("Device permissions") { DeviceAccessView() }
            }
            Section("Uses a connection") {
                Label("Chat, skills-assisted replies and voice turns use your chosen chat model.",systemImage:"bubble.left")
                Label("Image generation and edits use the provider and image model you choose in Images.",systemImage:"photo")
                Label("Web search needs a Responses API model with the web search tool.",systemImage:"globe")
                Label("Remote plugins need a compatible HTTPS MCP server. Its login is separate from your AI provider key.",systemImage:"network")
                Text("Permuse uses API access. A ChatGPT app subscription does not supply an API key or include API usage.").font(.footnote)
            }
        }.navigationTitle("Capabilities").navigationBarTitleDisplayMode(.inline)
    }
}

private struct AssistantSendPreview: View {
    @EnvironmentObject private var studio: Studio
    var body: some View {
        Form {
            Section("Destination") { Text(studio.routeProvider?.base ?? "Choose a provider in chat.").textSelection(.enabled); Text(studio.routeModel ?? "No model selected").font(.caption.monospaced()) }
            let instructions = studio.turnInstructions
            if !instructions.isEmpty { Section("Instructions, skill and memory") {
                Toggle("Include instructions this time",isOn:$studio.includeInstructions)
                Text(verbatim:instructions).font(.footnote).textSelection(.enabled)
            } }
            Section { ForEach(studio.completeHistory) { entry in
                Toggle(isOn:Binding(get:{ !studio.excludedTurnIDs.contains(entry.id) },set:{ included in
                    if included { studio.excludedTurnIDs.remove(entry.id) } else { studio.excludedTurnIDs.insert(entry.id) }
                })) { VStack(alignment:.leading,spacing:4) {
                    Text(entry.role == .user ? "You" : "Assistant").font(.caption.weight(.semibold)); Text(verbatim:entry.text).font(.subheadline)
                    if entry.imageID != nil {Label("Includes an image",systemImage:"photo").font(.caption)}
                    if let file = entry.upload {Label(file.name,systemImage:"doc").font(.caption)}
                } }
            }; if studio.completeHistory.isEmpty {Text("No earlier messages.").foregroundStyle(.secondary)} }
            header:{Text("Earlier messages")} footer:{Text("Uncheck a message to omit it and its attachments from the next send only. The transcript on this phone stays intact.")}
            Section("Your next message") {
                TextField("Edit your draft",text:$studio.draft,axis:.vertical).lineLimit(2...12)
                if studio.imageDraft != nil { Button("Remove draft image",role:.destructive) { studio.imageDraft = nil } }
                if let file = studio.uploadDraft { Button("Remove " + file.name,role:.destructive) { studio.uploadDraft = nil } }
            }
        }.navigationTitle("Send preview").navigationBarTitleDisplayMode(.inline)
    }
}
