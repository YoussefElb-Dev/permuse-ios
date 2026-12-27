import SwiftUI

struct AssistantPluginRemoteView: View {
    let append: (String) throws -> Void
    @State private var form = AssistantPluginConnectionForm()
    @State private var remember = false
    @State private var client: AssistantPluginClient?
    @State private var job: Task<Void, Never>?
    @State private var notice: String?
    @State private var noticeIcon = "info.circle"
    @AppMotion private var motion
    @Environment(\.dynamicTypeSize) private var type
    private let credentials = AssistantPluginCredentials()

    init(append: @escaping (String) throws -> Void) { self.append = append }

    var body: some View {
        List {
            if let client {
                Section("Connected to") {
                    Text(verbatim: client.endpoint.url.absoluteString).font(.callout.monospaced()).textSelection(.enabled)
                    Text("MCP \(client.version) · \(client.usesToken ? "Bearer token" : "No token")").font(.footnote).foregroundStyle(Ink.muted)
                    Button(job == nil ? "Disconnect" : "Disconnecting…") { disconnect(client) }.disabled(job != nil)
                }
                Section("Available tools") {
                    if client.tools.isEmpty { AssistantToolNote("This server has no tools available for this connection.", icon: "tray") }
                    ForEach(client.tools) { tool in
                        NavigationLink {
                            AssistantPluginArgumentsView(client: client, tool: tool, append: append)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: tool.name).font(.system(.headline, design: .default)).foregroundStyle(Ink.paper)
                                if !tool.detail.isEmpty { Text(verbatim: tool.detail).lineLimit(type.isAccessibilitySize ? nil : 3).font(.subheadline).foregroundStyle(Ink.muted) }
                            }.padding(.vertical, 3)
                        }
                    }
                }.disabled(job != nil)
            } else {
                Section {
                    TextField("https://server.example/mcp", text: Binding(get: { form.address }, set: { form.editAddress($0); notice = nil }))
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityLabel("MCP endpoint")
                    SecureField("Bearer token (optional)", text: $form.token)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().privacySensitive()
                    Toggle("Save this connection on this iPhone", isOn: $remember)
                } header: { Text("Server") } footer: {
                    Text("Use a server you trust. Saving replaces the one saved plugin connection. Its address and optional token are stored in this iPhone’s Keychain.")
                }.disabled(job != nil)
                Section {
                    if let endpoint = try? AssistantPluginEndpoint(form.address) {
                        Text(verbatim: endpoint.url.absoluteString).textSelection(.enabled).font(.callout.monospaced())
                    } else { Text("Enter the server’s HTTPS address above to preview the destination.").font(.footnote).foregroundStyle(Ink.muted) }
                    if job != nil {
                        ProgressView("Listing tools…")
                        Button("Cancel connection") { job?.cancel() }
                    } else {
                        Button("Connect and list tools", systemImage: "network", action: connect).disabled(form.address.isEmpty)
                    }
                } header: { Text("Discovery destination") } footer: {
                    Text("Connect sends the app’s MCP details and any entered token to this address, then requests the tool list. It sends no chat text and runs no tools.")
                }
                Section("Saved connection") {
                    Button("Load saved connection") {
                        do {
                            if let saved = try credentials.load() { form.load(saved); remember = true; report("Saved connection loaded. Review the address before connecting.", icon: "checkmark.circle") }
                            else { report("There is no saved plugin connection.", icon: "info.circle") }
                        } catch { report(error.localizedDescription) }
                    }
                    Button("Forget saved connection", role: .destructive) {
                        do { try credentials.forget(); form.token = ""; remember = false; report("Saved plugin connection cleared.", icon: "checkmark.circle") }
                        catch { report(error.localizedDescription) }
                    }
                }.disabled(job != nil)
            }
            if let notice { Section("Connection status") { AssistantToolNote(notice, icon: noticeIcon).transition(motion.appear) } }
        }
        .folioForm().navigationTitle("MCP connection").navigationBarTitleDisplayMode(.inline)
        .onDisappear { job?.cancel() }
    }

    private func report(_ message: String, icon: String = "exclamationmark.triangle") {
        withAnimation(motion.feedback) { notice = message; noticeIcon = icon }
    }

    private func connect() {
        guard job == nil else { return }
        do {
            let endpoint = try AssistantPluginEndpoint(form.address), token = form.token, shouldSave = remember
            try AssistantPluginWire.validateToken(token)
            notice = nil
            job = Task { @MainActor in
                defer { job = nil }
                do {
                    let connection = try await AssistantPluginClient.connect(to: endpoint, token: token)
                    try Task.checkCancellation()
                    if shouldSave {
                        do { try credentials.save(endpoint: endpoint, token: token) }
                        catch { report("Connected, but could not save the connection: " + error.localizedDescription) }
                    }
                    form.token = ""
                    client = connection
                } catch { report(Task.isCancelled ? "Connection canceled." : error.localizedDescription, icon: Task.isCancelled ? "info.circle" : "exclamationmark.triangle") }
            }
        } catch { report(error.localizedDescription) }
    }

    private func disconnect(_ connection: AssistantPluginClient) {
        guard job == nil else { return }
        job = Task { @MainActor in
            defer { client = nil; job = nil }
            do { try await connection.disconnect(); report("Disconnected.", icon: "checkmark.circle") }
            catch { report("Disconnected on this iPhone. The server did not confirm closing the session.") }
        }
    }
}

private struct AssistantPluginArgumentsView: View {
    let client: AssistantPluginClient
    let tool: AssistantPluginTool
    let append: (String) throws -> Void
    private let schema: AssistantPluginSchema?
    @State private var entries: [String: String] = [:]
    @State private var rawMode = false
    @State private var rawEdited = false
    @State private var arguments = "{}"
    @State private var review: AssistantPluginInvocation?
    @State private var failure: String?
    @Environment(\.dynamicTypeSize) private var type
    @ScaledMetric(relativeTo: .body) private var editorHeight: CGFloat = 120

    init(client: AssistantPluginClient, tool: AssistantPluginTool, append: @escaping (String) throws -> Void) {
        self.client = client
        self.tool = tool
        self.append = append
        schema = AssistantPluginSchema(tool.schema)
    }

    var body: some View {
        Form {
            Section("Tool") {
                Text(verbatim: tool.name).font(.system(.title3, design: .default).weight(.semibold))
                if !tool.detail.isEmpty { Text(verbatim: tool.detail).font(.subheadline).foregroundStyle(Ink.muted) }
                DisclosureGroup("Input schema") { Text(verbatim: tool.schema).font(.footnote.monospaced()).textSelection(.enabled) }
            }
            if let schema {
                if type.isAccessibilitySize { modePicker(schema).pickerStyle(.menu) }
                else { modePicker(schema).pickerStyle(.segmented) }
                if !rawMode {
                    Section {
                        if schema.fields.isEmpty { AssistantToolNote("No named fields. Use raw JSON if you need additional arguments.") }
                        ForEach(schema.fields) { field in editor(for: field) }
                    } header: { Text("Arguments") } footer: { Text("Leave optional fields unset to omit them. Review uses the visible editor.") }
                }
            }
            if schema == nil || rawMode { Section {
                TextEditor(text: Binding(get: { arguments }, set: { arguments = $0; rawEdited = true }))
                    .font(.body.monospaced()).scrollContentBackground(.hidden).frame(minHeight: editorHeight)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().privacySensitive().accessibilityLabel("JSON arguments")
            } header: { Text("Arguments (JSON object)") } footer: {
                Text(schema == nil ? "This schema uses raw JSON. See the input schema above. Use {} for no arguments." : "The form and raw editor keep separate edits. Review uses the JSON shown here.")
            } }
            Button("Review call", systemImage: "list.bullet.rectangle") {
                do {
                    let input: String
                    if let schema, !rawMode { input = try schema.arguments(entries) } else { input = arguments }
                    review = try .init(endpoint: client.endpoint, tool: tool, input: input)
                    failure = nil
                }
                catch { failure = error.localizedDescription }
            }
            if let failure { AssistantToolNote(failure, icon: "exclamationmark.triangle") }
        }
        .folioForm().navigationTitle("Tool arguments").navigationBarTitleDisplayMode(.inline)
        .sheet(item: $review) { call in
            AssistantPluginConfirmView(client: client, call: call, append: append)
        }
    }

    private func modePicker(_ schema: AssistantPluginSchema) -> some View {
        Picker("Argument editor", selection: Binding(get: { rawMode }, set: { raw in
            if raw, !rawEdited, let partial = try? schema.arguments(entries, requireAll: false) { arguments = partial }
            rawMode = raw
            failure = nil
        })) {
            Text("Guided form").tag(false)
            Text("Raw JSON").tag(true)
        }
    }

    private func editor(for field: AssistantPluginSchema.Field) -> some View {
        let value = Binding<String>(get: { entries[field.id] ?? "" }, set: { entries[field.id] = $0 })
        let label = field.id + (field.required ? " (required)" : " (optional)")
        return VStack(alignment: .leading, spacing: 4) {
            if !field.choices.isEmpty {
                Picker(label, selection: value) {
                    Text(field.required ? "Choose a value" : "Not set").tag("")
                    ForEach(field.choices, id: \.self) { option in Text(verbatim: option).tag(option) }
                }
            } else {
                Text(verbatim: label).font(.subheadline)
                TextField(field.kind == .integer ? "Whole number" : (field.kind == .number ? "Number" : "Text"), text: value)
                    .keyboardType(field.kind == .string ? .default : .numbersAndPunctuation)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityLabel(label)
            }
            if !field.detail.isEmpty { Text(verbatim: field.detail).font(.footnote).foregroundStyle(Ink.muted) }
        }.privacySensitive()
    }
}

private struct AssistantPluginConfirmView: View {
    let client: AssistantPluginClient
    let call: AssistantPluginInvocation
    let append: (String) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var job: Task<Void, Never>?
    @State private var attempted = false
    @State private var result: AssistantPluginOutput?
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            if let result { AssistantPluginResultEditor(result: result, append: append) }
            else {
                Form {
                    Section("Destination") {
                        Text(verbatim: call.endpoint.url.absoluteString).font(.callout.monospaced()).textSelection(.enabled)
                        Text(client.usesToken ? "Uses the connection’s bearer token." : "No bearer token.").font(.footnote).foregroundStyle(Ink.muted)
                    }
                    Section("Tool") { Text(verbatim: call.name).font(.system(.headline, design: .default)) }
                    Section("Arguments to send") { Text(verbatim: call.arguments).font(.callout.monospaced()).textSelection(.enabled).privacySensitive() }
                    Section {
                        if job != nil { ProgressView("Waiting for the server…") }
                        else if !attempted { Button("Send arguments and run tool", action: run) }
                        if let failure { AssistantToolNote(failure, icon: "exclamationmark.triangle") }
                    } footer: {
                        Text(attempted ? "Stopping the wait does not undo a call already received by the server. Check its state before running the tool again." : "Running this tool sends the arguments above. Depending on the tool, it may change data on the server.")
                    }
                }
                .folioForm().navigationTitle("Confirm tool call").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) {
                    Button(job != nil ? "Stop waiting" : (attempted ? "Close" : "Cancel")) { job?.cancel(); dismiss() }
                } }
            }
        }
        .interactiveDismissDisabled(job != nil)
        .onDisappear { job?.cancel() }
    }

    private func run() {
        guard !attempted else { return }
        attempted = true
        job = Task { @MainActor in
            defer { job = nil }
            do {
                let output = try await client.call(call)
                try Task.checkCancellation()
                result = output
            } catch { if !Task.isCancelled { failure = error.localizedDescription } }
        }
    }
}
