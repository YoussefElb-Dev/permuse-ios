import SwiftUI
import UniformTypeIdentifiers

/// Independent of the current chat. Only the optional web step can access a provider.
struct LocalIntelligenceView: View {
    @EnvironmentObject private var studio: Studio
    @Environment(\.scenePhase) private var phase
    @State private var building = false
    @State private var plan = AIWorkflow()
    @State private var saved: [AIWorkflow] = []
    @State private var input = ""
    @State private var title = ""
    @State private var run: WorkflowRun?
    @State private var answer: ResearchAnswer?
    @State private var reviewed = ""
    @State private var unavailable = OnDeviceIntelligence.unavailableReason
    @State private var ticket: UUID?
    @State private var approval: SearchReview?
    @State private var issue: String?
    @State private var exporting = false
    @State private var document = MarkdownDocument(text: "")

    private struct SearchReview: Equatable {
        let provider: UUID, base: String, model: String, query: String, thread: UUID?, epoch: Int
    }

    private var accessible: Bool {
        !studio.locked && !studio.recoveryNeeded && studio.library.lastThread == studio.thread?.id && studio.canAccess(studio.thread?.project)
    }

    private var route: SearchReview? {
        guard accessible, !studio.ephemeral, let run, run.current == .webSearch,
              let provider = studio.routeProvider, let model = studio.routeModel, !model.isEmpty else { return nil }
        return SearchReview(provider: provider.id, base: provider.base, model: model, query: run.input,
                            thread: studio.thread?.id, epoch: studio.privacyEpoch)
    }

    private var store: WorkflowStore {
        WorkflowStore(folder: studio.disk.folder.appendingPathComponent("Workflows", isDirectory: true))
    }

    var body: some View {
        List {
            if !accessible {
                ContentUnavailableView("Workspace locked", systemImage: "lock", description: Text("Open an unlocked workspace first."))
            } else if let run {
                execution(run)
            } else {
                editor
            }
        }
        .folioForm().navigationTitle(building ? "AI Workflows" : "On-device AI")
        .navigationBarTitleDisplayMode(.inline).scrollDismissesKeyboard(.interactively)
        .privacySensitive()
        .onAppear { refresh() }
        .onDisappear { cancel() }
        .onChange(of: phase) { _, value in
            if value == .background { clear() }
            if value == .active { refresh() }
        }
        .onChange(of: studio.privacyEpoch) { _, _ in clear() }
        .onChange(of: studio.library.lastThread) { _, _ in clear() }
        .onChange(of: accessible) { _, allowed in if !allowed { clear() } else { refresh() } }
        .onChange(of: route) { _, value in if approval != nil && approval != value { cancel() } }
        .task(id: ticket) { [ticket] in
            if let ticket { await perform(ticket) }
        }
        .alert("AI Workflows", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
            Button("OK") { issue = nil }
        } message: { Text(verbatim: issue ?? "") }
        .fileExporter(isPresented: $exporting, document: document, contentType: MarkdownDocument.readableContentTypes[0],
                      defaultFilename: "Permuse result.md") { result in
            document = MarkdownDocument(text: "")
            if case .failure = result { issue = "Couldn’t export this document. Try another location." }
        }
    }

    @ViewBuilder private var editor: some View {
        Section {
            if building {
                Button("Back to on-device AI") { building = false; plan = AIWorkflow() }
            } else {
                Button("AI Workflows") { building = true; plan = .brief; refresh() }
            }
        } footer: {
            Text(building ? "Use your notes offline, or replace the first step with a web search. Review and edit each result before continuing." : "No API key. Only the text you enter is used. No chat history or cloud fallback. Open AI Workflows to combine steps.")
        }
        if building { builder }
        if plan.steps.contains(where: { $0.needsModel }) { modelStatus }
        Section {
            TextField(plan.steps.first == .webSearch ? "Search question" : "Ask a question or paste notes", text: $input, axis: .vertical)
                .lineLimit(3...12).accessibilityIdentifier("local-ai-input")
            if plan.steps.contains(.createDocument) {
                TextField("Document title (optional)", text: $title)
            }
            Button(plan.steps.first == .webSearch ? "Review web request" : "Run on this iPhone") { start() }
                .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || plan.steps.isEmpty ||
                          (plan.steps.contains(where: { $0.needsModel }) && unavailable != nil))
                .accessibilityIdentifier("local-ai-run")
            if !input.isEmpty { Button("Clear text", role: .destructive) { input = ""; title = "" } }
        } header: { Text("Input") } footer: {
            Text("Input and results are cleared in the background. Check AI output for mistakes before using it.")
        }
        if building && !studio.ephemeral { recipes }
    }

    private var modelStatus: some View {
        Section {
            if let unavailable {
                AssistantToolNote(unavailable, icon: "cpu")
                Button("Check availability again") { self.unavailable = OnDeviceIntelligence.unavailableReason }
            } else {
                Label("Apple Intelligence ready · offline", systemImage: "cpu")
            }
        } footer: { Text("Up to 8 KB per model step. Some languages and longer prompts may not fit the model.") }
    }

    private var builder: some View {
        Section {
            ForEach(plan.steps, id: \.self) { step in
                Text(verbatim: step.rawValue)
            }
            .onMove { plan.steps.move(fromOffsets: $0, toOffset: $1) }
            .onDelete { plan.steps.remove(atOffsets: $0) }
            HStack {
                Menu("Add step") {
                    ForEach(AIWorkflow.Step.allCases.filter { !plan.steps.contains($0) }, id: \.self) { step in
                        Button(step.rawValue) { add(step) }
                    }
                }.disabled(plan.steps.count == AIWorkflow.Step.allCases.count)
                Spacer()
                EditButton()
            }.buttonStyle(.borderless)
            if plan.steps.first == .research && !plan.steps.contains(.webSearch) {
                Button("Use web research instead") { plan.steps[0] = .webSearch }
            } else if plan.steps.first == .webSearch && !plan.steps.contains(.research) {
                Button("Use supplied notes instead") { plan.steps[0] = .research }
            }
            if plan.steps.contains(.translate) {
                Picker("Translate into", selection: $plan.language) {
                    ForEach(AIWorkflow.Language.allCases, id: \.self) { Text(verbatim: $0.rawValue).tag($0) }
                }
            }
            Button("New workflow") { plan = AIWorkflow(steps: []) }
        } header: { Text("Steps in order") } footer: {
            Text("Edit to reorder or remove steps. Web research must come first and requires approval each time. Create document formats the final text as Markdown.")
        }
    }

    private var recipes: some View {
        Section {
            TextField("Workflow name", text: $plan.name)
            Button(saved.contains(where: { $0.id == plan.id }) ? "Update workflow" : "Save workflow") {
                do { try store.save(plan); saved = try store.load() }
                catch { report(error) }
            }
            ForEach(saved) { item in
                Button { plan = item } label: {
                    VStack(alignment: .leading) {
                        Text(verbatim: item.name)
                        Text(verbatim: item.steps.map(\.rawValue).joined(separator: " → ")).font(.caption).foregroundStyle(Ink.muted)
                    }
                }.swipeActions {
                    Button("Delete", role: .destructive) {
                        do { try store.delete(item.id); saved = try store.load() }
                        catch { report(error) }
                    }
                }
            }
        } header: { Text("Reusable workflows") } footer: {
            Text("Tap to load, swipe to delete. Only the name, steps and language are saved on this iPhone across projects. Don’t include private information in names.")
        }
    }

    private func add(_ step: AIWorkflow.Step) {
        if step == .webSearch { plan.steps.insert(step, at: 0) }
        else if let last = plan.steps.firstIndex(of: .createDocument) { plan.steps.insert(step, at: last) }
        else { plan.steps.append(step) }
    }

    @ViewBuilder private func execution(_ active: WorkflowRun) -> some View {
        if let step = active.current {
            Section("Step \(active.next + 1) of \(active.plan.steps.count)") {
                Text(verbatim: step.rawValue).font(.headline)
                if ticket != nil {
                    ProgressView(step == .webSearch ? "Searching online…" : "Working on this iPhone…")
                    Button("Stop", role: .cancel) { cancel() }
                } else if let answer {
                    Text("Review and edit the result").font(.subheadline)
                    TextField("Result", text: $reviewed, axis: .vertical).lineLimit(4...20)
                    if active.next + 1 < active.plan.steps.count {
                        Button("Continue to " + active.plan.steps[active.next + 1].rawValue) { accept(answer, in: active) }
                    } else {
                        Button("Finish review") { accept(answer, in: active) }
                    }
                    if step != .webSearch { Button("Run step again") { schedule() } }
                } else if step == .webSearch {
                    if RequestPolicy.localOnly {
                        AssistantToolNote("Local-only mode blocks web search. Cancel and use supplied notes instead.")
                    } else if let route {
                        Text(verbatim: route.base).font(.callout.monospaced())
                        Text(verbatim: route.model)
                        Text(verbatim: route.query).textSelection(.enabled)
                        AssistantToolNote("Send only this question to this provider for web search? Provider fees may apply. Retrying could incur another charge. No other step sends data online.", icon: "globe")
                        Button("Approve web search") { schedule(route) }
                    } else {
                        AssistantToolNote("Choose a provider and compatible Responses API model in a regular workspace or use supplied notes offline.")
                    }
                } else {
                    Text(verbatim: active.input).textSelection(.enabled)
                    Button("Retry on this iPhone") { schedule() }
                }
            }
            if let answer, !answer.sources.isEmpty, step != .createDocument {
                Section("Sources · included in export") {
                    ForEach(answer.sources) { source in
                        VStack(alignment: .leading) {
                            Text(verbatim: source.title)
                            Text(verbatim: source.url.absoluteString).font(.caption).textSelection(.enabled)
                        }
                    }
                }
            }
        } else {
            Section("Reviewed result") {
                Text(verbatim: active.exportText).textSelection(.enabled)
                Button("Export Markdown", systemImage: "square.and.arrow.up") {
                    document = MarkdownDocument(text: active.exportText); exporting = true
                }
                Button("Use result as new input") { input = active.input; resetRun() }
            }
        }
        Button(active.current == nil ? "Done" : "Cancel workflow") { resetRun() }
    }

    private func start() {
        do {
            let active = try WorkflowRun(plan: plan, input: input, title: title)
            run = active
            if active.current != .webSearch { schedule() }
        } catch { report(error) }
    }

    private func accept(_ result: ResearchAnswer, in active: WorkflowRun) {
        do {
            var updated = active
            try updated.accept(result, reviewed: reviewed)
            run = updated; answer = nil; reviewed = ""
            if updated.current != nil { schedule() }
        } catch { report(error) }
    }

    private func schedule(_ review: SearchReview? = nil) {
        guard ticket == nil, accessible, phase == .active else { return }
        answer = nil; reviewed = ""; approval = review; ticket = UUID()
    }

    @MainActor private func perform(_ id: UUID) async {
        defer { if ticket == id { cancel() } }
        guard ticket == id, let active = run, accessible, phase == .active else { return }
        let epoch = studio.privacyEpoch, thread = studio.library.lastThread
        do {
            try Task.checkCancellation()
            var search: WorkflowRun.Search?
            if active.current == .webSearch {
                guard let approval, approval == route, approval.query == active.input else { throw WorkflowFailure.consent }
                let base = try Endpoint.base(approval.base)
                try RequestPolicy.checkNetwork()
                let key = try studio.vault.get(approval.provider)
                search = { query in
                    try Task.checkCancellation()
                    return try await PortalClient().search(base: base, key: key, model: approval.model, question: query)
                }
            }
            let result = try await active.perform(generate: { instructions, input in
                try await OnDeviceIntelligence.generate(instructions: instructions, input: input)
            }, approvedSearch: search)
            try Task.checkCancellation()
            guard ticket == id, accessible, epoch == studio.privacyEpoch, thread == studio.library.lastThread,
                  approval == nil || approval == route else { return }
            answer = result; reviewed = result.text
        } catch {
            if !Task.isCancelled, ticket == id { report(error) }
        }
    }

    private func refresh() {
        unavailable = OnDeviceIntelligence.unavailableReason
        guard accessible, !studio.ephemeral, building else { return }
        do { saved = try store.load() } catch { saved = []; report(error) }
    }

    private func report(_ error: Error) {
        if error is WorkflowFailure || error is LocalFailure || error is ResearchFailure || error is PortalError || error is RequestPolicy.Offline {
            issue = error.localizedDescription
        } else if run?.current == .webSearch {
            issue = "Search failed. Check the provider, credentials and connection."
        } else { issue = "Couldn’t access workflows. Unlock this iPhone and try again." }
    }

    private func cancel() { ticket = nil; approval = nil }
    private func resetRun() { cancel(); answer = nil; reviewed = ""; run = nil }
    private func clear() {
        resetRun(); input = ""; title = ""; saved = []; issue = nil
        plan = building ? .brief : AIWorkflow()
        exporting = false; document = MarkdownDocument(text: "")
    }
}
