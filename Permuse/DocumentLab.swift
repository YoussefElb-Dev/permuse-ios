import SwiftUI
import UniformTypeIdentifiers

/// Push inside Chat tools. The epoch owns all selections, excerpts and export
/// buffers so relocking projects discards the entire previous session.
struct DocumentLab: View {
    @EnvironmentObject private var studio: Studio
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if studio.locked || studio.ephemeral || phase == .background {
                ContentUnavailableView("Documents unavailable", systemImage: "lock",
                                       description: Text("Open an unlocked, saved workspace to use document tools."))
            } else {
                DocumentSession().id(studio.privacyEpoch)
            }
        }
        .privacySensitive()
        .navigationTitle("Documents")
    }
}

private struct DocumentSession: View {
    enum Panel: String, CaseIterable { case export = "Export", compare = "Compare", search = "Search" }
    @State private var panel = Panel.export

    var body: some View {
        List {
            Picker("Document tool", selection: $panel) {
                ForEach(Panel.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            switch panel {
            case .export: ConversationExportPanel()
            case .compare: ComparisonPanel()
            case .search: KnowledgePanel()
            }
        }.folioForm()
    }
}

private struct ExportFile: FileDocument {
    static var readableContentTypes: [UTType] { ConversationExport.Format.allCases.map(\.type) }
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = bytes
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

private struct ConversationExportPanel: View {
    @EnvironmentObject private var studio: Studio
    @State private var format = ConversationExport.Format.pdf
    @State private var preparing = false
    @State private var presenting = false
    @State private var document: ExportFile?
    @State private var errorText: String?

    var body: some View {
        Section("Export conversation") {
            if let chat = studio.thread {
                Text(chat.title).font(.headline)
                Text("Saves message text only. Drafts, private notes, attachments and replies still being written are excluded. The saved copy is outside project lock protection.")
                    .font(.footnote).foregroundStyle(.secondary)
                Picker("Format", selection: $format) {
                    ForEach(ConversationExport.Format.allCases, id: \.self) { Text($0.label).tag($0) }
                }.disabled(preparing || presenting)
                Button {
                    errorText = nil
                    preparing = true
                } label: {
                    if preparing { ProgressView("Preparing…") }
                    else { Label("Save to Files", systemImage: "square.and.arrow.up") }
                }.disabled(preparing || presenting || studio.busyHere)
                if let errorText { Text(errorText).foregroundStyle(.red) }
            } else {
                Text("Open a saved conversation to export its messages.")
            }
        }
        .task(id: preparing) {
            guard preparing, let chat = studio.thread, !studio.locked, !studio.ephemeral else { return }
            defer { preparing = false }
            let epoch = studio.privacyEpoch
            do {
                let snapshot = ConversationExport(chat)
                let bytes = try await snapshot.render(format)
                try Task.checkCancellation()
                guard studio.privacyEpoch == epoch, !studio.locked, studio.thread?.id == chat.id else { return }
                document = ExportFile(data: bytes)
                presenting = true
            } catch is CancellationError { return }
            catch { errorText = error.localizedDescription }
        }
        .fileExporter(isPresented: $presenting, document: document, contentType: format.type,
                      defaultFilename: "Permuse conversation." + format.rawValue) { result in
            document = nil
            if case .failure(let error) = result { errorText = error.localizedDescription }
        }
        .onChange(of: presenting) { _, active in if !active { document = nil } }
    }
}

private extension ConversationExport {
    // Nonisolated async entry point keeps CPU work off SwiftUI's main actor
    // without detaching it from the view task's cancellation.
    func render(_ format: Format) async throws -> Data { try data(format) }
}

private struct ComparisonPanel: View {
    @EnvironmentObject private var studio: Studio
    @State private var original: UUID?
    @State private var revision: UUID?
    @State private var rows: [DocumentComparison.Row] = []
    @State private var changesOnly = true
    @State private var loading = false
    @State private var failure: String?

    var body: some View {
        let files = studio.bench.files.filter { $0.pages.contains { !$0.isEmpty } }
        Section("Compare documents") {
            Text("Compare the extracted text of two imported files, not their formatting or images. Import limits may exclude later pages.")
                .font(.footnote).foregroundStyle(.secondary)
            if files.count < 2 {
                Text("Import two readable documents from Files first.")
            } else {
                filePicker("Original", files, $original)
                filePicker("Revised", files, $revision)
                if original != nil && original == revision { Text("Choose two different documents.") }
            }
            if let failure { Text(failure).foregroundStyle(.red) }
            if loading { ProgressView("Comparing…") }
        }
        .task(id: [original, revision]) {
            rows = []; failure = nil; loading = false
            guard original != revision, let a = files.first(where: { $0.id == original }),
                  let b = files.first(where: { $0.id == revision }) else { return }
            loading = true
            do {
                let result = try await DocumentComparison.compute(a.pages, b.pages)
                try Task.checkCancellation()
                rows = result
            } catch is CancellationError { return }
            catch { failure = error.localizedDescription }
            loading = false
        }
        if !rows.isEmpty {
            let added = rows.filter { $0.kind == .added }.count
            let removed = rows.filter { $0.kind == .removed }.count
            let visible = changesOnly ? rows.filter { $0.kind != .unchanged } : rows
            Section("\(added) added · \(removed) removed") {
                Toggle("Changes only", isOn: $changesOnly)
                if visible.isEmpty { Text("No differences in the extracted text.") }
                ForEach(visible.indices, id: \.self) { index in
                    let row = visible[index]
                    let color: Color = row.kind == .added ? .green : (row.kind == .removed ? .red : .primary)
                    HStack(alignment: .top) {
                        Text(row.kind == .added ? "+" : (row.kind == .removed ? "−" : " ")).bold()
                        Text(verbatim: row.text.isEmpty ? "↵" : row.text).strikethrough(row.kind == .removed)
                    }
                    .foregroundStyle(color)
                    .listRowBackground(color.opacity(row.kind == .unchanged ? 0 : 0.09))
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(Text("\(String(describing: row.kind)): \(row.text)"))
                }
            }
        }
    }

    private func filePicker(_ title: String, _ files: [SourceFile], _ selection: Binding<UUID?>) -> some View {
        Picker(title, selection: selection) {
            Text("Choose file").tag(nil as UUID?)
            ForEach(files) { file in Text("\(file.name) · \(file.tag)").tag(Optional(file.id)) }
        }
    }
}

private extension DocumentComparison {
    static func compute(_ a: [String], _ b: [String]) async throws -> [Row] { try compare(a, b) }
}

private struct KnowledgePanel: View {
    @EnvironmentObject private var studio: Studio
    @State private var selected: Set<UUID> = []
    @State private var query = ""
    @State private var results: PersonalKnowledge.Results?
    @State private var searching = false
    @State private var failure: String?

    var body: some View {
        Section("Personal Knowledge Base") {
            Text("Search imported text and saved private notes across unlocked projects. Include chat messages only by selecting conversations below. Nothing is sent to a provider.")
                .font(.footnote).foregroundStyle(.secondary)
            DisclosureGroup("Conversations (\(selected.count))") {
                ForEach(studio.visibleThreads) { chat in
                    Button {
                        if !selected.insert(chat.id).inserted { selected.remove(chat.id) }
                    } label: {
                        Label(chat.title, systemImage: selected.contains(chat.id) ? "checkmark.circle.fill" : "circle")
                    }
                }
            }
            TextField("Search by topic or phrase", text: $query)
                .submitLabel(.search).onSubmit { start() }
            if searching {
                ProgressView("Searching on this device…")
                Button("Cancel") { searching = false }
            } else {
                Button("Search on this device") { start() }.disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let failure { Text(failure).foregroundStyle(.red) }
        }
        .onChange(of: selected) { _, _ in reset() }
        .onChange(of: query) { _, _ in reset() }
        .task(id: searching) {
            guard searching else { return }
            defer { searching = false }
            let passages = PersonalKnowledge.passages(studio, selected: selected)
            let epoch = studio.privacyEpoch
            do {
                let matches = try await PersonalKnowledge.search(query, in: passages)
                try Task.checkCancellation()
                guard epoch == studio.privacyEpoch, !studio.locked else { return }
                results = matches
            } catch is CancellationError { return }
            catch { failure = error.localizedDescription }
        }
        if let results {
            Section(results.semantic ? "Semantic and keyword matches" : "Keyword matches · no local language model") {
                if results.hits.isEmpty { Text("No matches. Try a different phrase or include more conversations.") }
                ForEach(results.hits.indices, id: \.self) { index in
                    let hit = results.hits[index]
                    VStack(alignment: .leading, spacing: 6) {
                        Text(hit.source).font(.caption.bold()).foregroundStyle(.secondary)
                        Text(verbatim: hit.text).textSelection(.enabled)
                    }
                }
            }
        }
    }

    private func start() {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        results = nil; failure = nil; searching = true
    }

    private func reset() { searching = false; results = nil; failure = nil }
}
