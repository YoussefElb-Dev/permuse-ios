import SwiftUI

struct AssistantPluginRemoteView: View {
    let append: (String) throws -> Void
    @State private var form = AssistantPluginConnectionForm()
    @State private var remember = false
    @State private var client: AssistantPluginClient?
    @State private var job: Task<Void, Never>?
    @State private var notice: String?
    private let credentials = AssistantPluginCredentials()

    init(append: @escaping (String) throws -> Void) { self.append = append }

    var body: some View {
        List {
            if let client {
                Section("Connected to") {
                    Text(verbatim: client.endpoint.url.absoluteString).textSelection(.enabled)
                    Text("MCP \(client.version) · \(client.usesToken ? "Bearer token" : "No token")").font(.footnote)
                    Button(job == nil ? "Disconnect" : "Disconnecting…") { disconnect(client) }.disabled(job != nil)
                }
                Section("Available tools") {
                    if client.tools.isEmpty { Text("This server has no tools available for this connection.") }
                    ForEach(client.tools) { tool in
                        NavigationLink {
                            AssistantPluginArgumentsView(client: client, tool: tool, append: append)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: tool.name).font(.headline)
                                if !tool.detail.isEmpty { Text(verbatim: tool.detail).lineLimit(3).font(.footnote).foregroundStyle(.secondary) }
                            }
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
                    }
                    if job != nil {
                        ProgressView("Listing tools…")
                        Button("Cancel connection") { job?.cancel() }
                    } else {
                        Button("Connect and list tools", action: connect).disabled(form.address.isEmpty)
                    }
                } header: { Text("Discovery destination") } footer: {
                    Text("Connect sends the app’s MCP details and any entered token to this address, then requests the tool list. It sends no chat text and runs no tools.")
                }
                Section {
                    Button("Load saved connection") {
                        do {
                            if let saved = try credentials.load() { form.load(saved); remember = true; notice = "Saved connection loaded. Review the address before connecting." }
                            else { notice = "There is no saved plugin connection." }
                        } catch { notice = error.localizedDescription }
                    }
                    Button("Forget saved connection", role: .destructive) {
                        do { try credentials.forget(); form.token = ""; remember = false; notice = "Saved plugin connection cleared." }
                        catch { notice = error.localizedDescription }
                    }
                }.disabled(job != nil)
            }
            if let notice { Section { Text(verbatim: notice) } }
        }
        .navigationTitle("MCP connection").navigationBarTitleDisplayMode(.inline)
        .onDisappear { job?.cancel() }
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
                        catch { notice = "Connected, but could not save the connection: " + error.localizedDescription }
                    }
                    form.token = ""
                    client = connection
                } catch { notice = Task.isCancelled ? "Connection canceled." : error.localizedDescription }
            }
        } catch { notice = error.localizedDescription }
    }

    private func disconnect(_ connection: AssistantPluginClient) {
        guard job == nil else { return }
        job = Task { @MainActor in
            defer { client = nil; job = nil }
            do { try await connection.disconnect(); notice = "Disconnected." }
            catch { notice = "Disconnected on this iPhone. The server did not confirm closing the session." }
        }
    }
}

private struct AssistantPluginArgumentsView: View {
    let client: AssistantPluginClient
    let tool: AssistantPluginTool
    let append: (String) throws -> Void
    @State private var arguments = "{}"
    @State private var review: AssistantPluginInvocation?
    @State private var failure: String?

    var body: some View {
        Form {
            Section("Tool") {
                Text(verbatim: tool.name).font(.headline)
                if !tool.detail.isEmpty { Text(verbatim: tool.detail) }
                DisclosureGroup("Input schema") { Text(verbatim: tool.schema).font(.footnote.monospaced()).textSelection(.enabled) }
            }
            Section {
                TextEditor(text: $arguments).font(.body.monospaced()).frame(minHeight: 120)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().privacySensitive().accessibilityLabel("JSON arguments")
            } header: { Text("Arguments (JSON object)") } footer: { Text("Use {} if the tool takes no arguments. Include only what you intend to send.") }
            Button("Review call") {
                do { review = try .init(endpoint: client.endpoint, tool: tool, input: arguments); failure = nil }
                catch { failure = error.localizedDescription }
            }
            if let failure { Text(verbatim: failure) }
        }
        .navigationTitle("Tool arguments").navigationBarTitleDisplayMode(.inline)
        .sheet(item: $review) { call in
            AssistantPluginConfirmView(client: client, call: call, append: append)
        }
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
                        Text(client.usesToken ? "Uses the connection’s bearer token." : "No bearer token.").font(.footnote)
                    }
                    Section("Tool") { Text(verbatim: call.name) }
                    Section("Arguments to send") { Text(verbatim: call.arguments).font(.callout.monospaced()).textSelection(.enabled).privacySensitive() }
                    Section {
                        if job != nil { ProgressView("Waiting for the server…") }
                        else if !attempted { Button("Send arguments and run tool", action: run) }
                        if let failure { Text(verbatim: failure) }
                    } footer: {
                        Text(attempted ? "Stopping the wait does not undo a call already received by the server. Check its state before running the tool again." : "Running this tool sends the arguments above. Depending on the tool, it may change data on the server.")
                    }
                }
                .navigationTitle("Confirm tool call").navigationBarTitleDisplayMode(.inline)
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
