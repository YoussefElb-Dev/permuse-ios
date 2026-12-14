import SwiftUI
import UniformTypeIdentifiers

@MainActor struct AssistantSkillsView: View {
    @EnvironmentObject private var store: AssistantSkillsStore
    @EnvironmentObject private var studio: Studio

    var body: some View {
        let scope = AssistantSkillsScope(studio: studio)
        Group {
            if !scope.available {
                ContentUnavailableView(scope.isTemporary ? "Temporary chat" : "Conversation locked", systemImage: "lock",
                                       description: Text("Open an unlocked, regular chat to use skills and memory."))
            } else if let failure = store.loadError {
                ContentUnavailableView {
                    Label("Skills library unavailable", systemImage: "lock.doc")
                } description: { Text(failure) } actions: { Button("Try again") { store.reload() } }
            } else {
                AssistantSkillsPanel(scope: scope).id(scope)
            }
        }.tint(Ink.accent).background(Ink.canvas).navigationTitle("Skills & memory")
    }
}

private enum AssistantSkillsEditor: Identifiable {
    case skill(AssistantSkill), memory(AssistantMemory)
    var id: String {
        switch self {
        case .skill(let skill): return "skill:" + skill.id
        case .memory(let note): return "memory:" + note.id.uuidString
        }
    }
}

@MainActor private struct AssistantSkillsPanel: View {
    @EnvironmentObject private var studio: Studio
    @EnvironmentObject private var store: AssistantSkillsStore
    @Environment(\.dynamicTypeSize) private var type
    let scope: AssistantSkillsScope
    @State private var editor: AssistantSkillsEditor?
    @State private var importing = false
    @State private var importURL: URL?
    @State private var failure: String?

    var body: some View {
        let selectedID = store.selectedSkill(in: scope)?.id
        let notes = store.memories(in: scope)
        Form {
            Section {
                Picker("Skill", selection: Binding(get: { store.selectedSkill(in: scope)?.id }, set: { id in
                    change { try store.selectSkill(id, in: scope) }
                })) {
                    Text("None").tag(nil as String?)
                    ForEach(store.skills(in: scope)) { Text(verbatim: $0.name).tag(Optional($0.id)) }
                }
            } header: { Text("This conversation") } footer: {
                Text("Choosing a skill adds its instructions to future turns here. Choose None to remove it.")
            }
            Section("Skill library") {
                ForEach(store.skills(in: scope)) { skill in
                    Button { editor = .skill(skill) } label: {
                        AssistantToolEntry(title: skill.name, detail: skill.summary,
                                           icon: skill.id == selectedID ? "checkmark.circle.fill" : "text.book.closed")
                    }.accessibilityValue(skill.id == selectedID ? "Selected for this conversation" : "")
                }
                Button("Create skill", systemImage: "plus") { editor = .skill(.init(name: "", summary: "", instructions: "")) }
                Button("Import SKILL.md or text", systemImage: "square.and.arrow.down") { importing = true }.disabled(importURL != nil)
                if importURL != nil { ProgressView("Reading skill…") }
            }
            Section {
                Toggle("Use saved memories", isOn: Binding(get: { store.usesMemory(in: scope) }, set: { enabled in
                    change { try store.setMemoryEnabled(enabled, in: scope) }
                }))
                if notes.isEmpty {
                    AssistantToolNote(store.usesMemory(in: scope) ? "No memories here yet. Add a note you want to use in future chats." : "Memory is off. Turn it on to add your first note.", icon: "bookmark")
                }
                ForEach(notes) { note in
                    Button { editor = .memory(note) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: note.text).lineLimit(type.isAccessibilitySize ? nil : 2).foregroundStyle(Ink.paper)
                            Text((note.projectID == nil ? "Global" : "This project") + (note.enabled ? "" : " · Disabled"))
                                .font(.caption.weight(.medium)).foregroundStyle(Ink.muted)
                        }.multilineTextAlignment(.leading).padding(.vertical, 2)
                    }
                }
                Menu("Add memory") {
                    if let project = scope.projectID {
                        Button("This project only") { editor = .memory(.init(projectID: project, text: "")) }
                    }
                    Button("Global · all regular chats") { editor = .memory(.init(projectID: nil, text: "")) }
                }.disabled(!store.usesMemory(in: scope))
            } header: { Text("Memory") } footer: {
                Text("Only notes you write here are remembered. Turning memory off stops including them in future requests and keeps them available to edit or delete.")
            }
            Section {
                DisclosureGroup("Preview what will be included") {
                    let text = store.turnInstructions(for: studio)
                    Text(verbatim: text.isEmpty ? "No skill or memory will be included." : text).font(.footnote).textSelection(.enabled)
                }
            } header: { Text("Next message") } footer: {
                Text("This text goes to the selected provider when you send. If space runs out, the skill comes first, then project notes, then global notes.")
            }
        }
        .folioForm()
        .sheet(item: $editor) { item in
            NavigationStack {
                if AssistantSkillsScope(studio: studio) == scope {
                    switch item {
                    case .skill(let skill): AssistantSkillForm(skill: skill, scope: scope)
                    case .memory(let note): AssistantMemoryForm(note: note, scope: scope)
                    }
                }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: MarkdownDocument.readableContentTypes + [.plainText]) { result in
            guard AssistantSkillsScope(studio: studio) == scope else { return }
            do { importURL = try result.get() } catch { if !Self.cancelled(error) { failure = error.localizedDescription } }
        }
        .task(id: importURL) {
            guard let url = importURL else { return }
            defer { importURL = nil }
            do {
                let skill = try await Task.detached(priority: .userInitiated) { try AssistantSkillsFiles.importSkill(url) }.value
                try Task.checkCancellation()
                guard AssistantSkillsScope(studio: studio) == scope else { return }
                editor = .skill(skill) // Import is only a preview until Save.
            } catch { if !Task.isCancelled && !Self.cancelled(error) { failure = error.localizedDescription } }
        }
        .assistantSkillsError($failure)
    }

    private static func cancelled(_ error: Error) -> Bool { (error as? CocoaError)?.code == .userCancelled }

    private func change(_ action: () throws -> Void) {
        guard AssistantSkillsScope(studio: studio) == scope else { return }
        do { try action() } catch { failure = error.localizedDescription }
    }
}

@MainActor private struct AssistantSkillForm: View {
    @EnvironmentObject private var store: AssistantSkillsStore
    @EnvironmentObject private var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var skill: AssistantSkill
    @State private var failure: String?
    @State private var deleting = false
    @State private var exporting = false
    @State private var exported = false
    @AppMotion private var motion
    @ScaledMetric(relativeTo: .body) private var editorHeight: CGFloat = 150
    @State private var document = MarkdownDocument(text: "")
    let scope: AssistantSkillsScope

    init(skill: AssistantSkill, scope: AssistantSkillsScope) { _skill = State(initialValue: skill); self.scope = scope }
    private var builtIn: Bool { AssistantSkill.builtIns.contains { $0.id == skill.id } }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $skill.name)
                TextField("Short description", text: $skill.summary)
            } header: { Text("Skill details") } footer: {
                if builtIn { Text("Save a copy to keep your changes and leave the built-in skill intact.") }
            }
            Section {
                TextEditor(text: $skill.instructions).font(.body).scrollContentBackground(.hidden)
                    .frame(minHeight: editorHeight).accessibilityLabel("Skill instructions")
            } header: { Text("Instructions") } footer: {
                Text("Review the text before using it in chat. Skills can give instructions but cannot run scripts or open files.")
            }
            Section {
                Button("Export as SKILL.md", systemImage: "square.and.arrow.up") {
                    perform { document = MarkdownDocument(text: try AssistantSkillsMarkdown.export(skill)); exported = false; exporting = true }
                }
                if exported { AssistantToolNote("Skill exported.", icon: "checkmark.circle").transition(motion.appear) }
                if !builtIn && store.skills(in: scope).contains(where: { $0.id == skill.id }) {
                    Button("Delete skill", role: .destructive) { deleting = true }
                }
            }
        }
        .folioForm().navigationTitle(builtIn ? "Built-in skill" : "Edit skill").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button(builtIn ? "Save a copy" : "Save") {
                    perform {
                        var item = skill
                        if let source = AssistantSkill.builtIns.first(where: { $0.id == item.id }) {
                            item.id = UUID().uuidString
                            if item.name == source.name { item.name += " (copy)" }
                        }
                        try store.saveSkill(item, in: scope); dismiss()
                    }
                }
            }
        }
        .confirmationDialog("Delete this skill and remove it from every conversation?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete skill", role: .destructive) { perform { try store.deleteSkill(skill.id, in: scope); dismiss() } }
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: MarkdownDocument.readableContentTypes[0], defaultFilename: "SKILL.md") { result in
            switch result {
            case .success: withAnimation(motion.feedback) { exported = true }
            case .failure(let error): if (error as? CocoaError)?.code != .userCancelled { failure = error.localizedDescription }
            }
        }
        .assistantSkillsError($failure)
    }

    private func perform(_ action: () throws -> Void) {
        guard AssistantSkillsScope(studio: studio) == scope else { dismiss(); return }
        do { try action() } catch { failure = error.localizedDescription }
    }
}

@MainActor private struct AssistantMemoryForm: View {
    @EnvironmentObject private var store: AssistantSkillsStore
    @EnvironmentObject private var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var note: AssistantMemory
    @ScaledMetric(relativeTo: .body) private var editorHeight: CGFloat = 110
    @State private var failure: String?
    @State private var deleting = false
    let scope: AssistantSkillsScope

    init(note: AssistantMemory, scope: AssistantSkillsScope) { _note = State(initialValue: note); self.scope = scope }

    var body: some View {
        Form {
            Section {
                TextEditor(text: $note.text).font(.body).scrollContentBackground(.hidden)
                    .frame(minHeight: editorHeight).accessibilityLabel("Memory text")
                Toggle("Include when memory is on", isOn: $note.enabled)
            } header: { Text(note.projectID == nil ? "Global memory" : "Project memory") } footer: {
                Text(note.projectID == nil ? "Applies to all regular chats, including project chats." : "Applies only to regular chats in this unlocked project.")
            }
            if store.memories(in: scope).contains(where: { $0.id == note.id }) {
                Button("Delete memory", role: .destructive) { deleting = true }
            }
        }
        .folioForm().navigationTitle("Edit memory").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Save") { finish { try store.saveMemory(note, in: scope) } } }
        }
        .confirmationDialog("Delete this memory?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete memory", role: .destructive) { finish { try store.deleteMemory(note.id, in: scope) } }
        }
        .assistantSkillsError($failure)
    }

    private func finish(_ action: () throws -> Void) {
        guard AssistantSkillsScope(studio: studio) == scope else { dismiss(); return }
        do { try action(); dismiss() } catch { failure = error.localizedDescription }
    }
}

private extension View {
    func assistantSkillsError(_ message: Binding<String?>) -> some View {
        alert("Skills & memory", isPresented: Binding(get: { message.wrappedValue != nil }, set: { if !$0 { message.wrappedValue = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(message.wrappedValue ?? "") }
    }
}
