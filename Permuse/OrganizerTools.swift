import SwiftUI

/// Push from the tools hub. Only the final review screen can change the composer.
struct OrganizerTools: View {
    private let close: () -> Void
    @State private var sheet: SystemSheet?
    @State private var contactFields: [OrganizerChoice] = []
    @State private var showFields = false
    @State private var notice: String?

    private enum SystemSheet: String, Identifiable {
        case contact, event
        var id: Self { self }
    }

    init(close: @escaping () -> Void) { self.close = close }

    var body: some View {
        List {
            Section {
                Button {
                    contactFields = []
                    notice = "No contact selected. Choose a contact to try again."
                    sheet = .contact
                } label: { Label("Choose contact details", systemImage: "person.crop.circle") }
                NavigationLink {
                    OrganizerEventWindow(close: close)
                } label: { Label("Choose calendar events", systemImage: "calendar") }
                NavigationLink {
                    OrganizerReminderLists(creating: false, close: close)
                } label: { Label("Choose reminders", systemImage: "checklist") }
            } header: { Text("Add to your draft") } footer: {
                Text("Pick individual contact fields, events, or reminders. You can edit the text before adding it. Nothing is sent until you send the message.")
            }
            Section {
                Button {
                    notice = "Event editor closed. No event was created."
                    sheet = .event
                } label: { Label("Create an event", systemImage: "calendar.badge.plus") }
                NavigationLink {
                    OrganizerReminderLists(creating: true, close: close)
                } label: { Label("Create a reminder", systemImage: "plus.circle") }
            } header: { Text("Create on your device") } footer: {
                Text("You choose what to save. The Calendar editor needs no calendar permission. Choosing a reminder list asks for Reminders access.")
            }
            if sheet == nil, let notice { Section { Text(notice).foregroundStyle(.secondary) } }
        }.folioForm()
        .navigationTitle("Organizer")
        .sheet(item: $sheet, onDismiss: { showFields = !contactFields.isEmpty }) { item in
            switch item {
            case .contact:
                OrganizerContactPicker { fields in
                    contactFields = fields ?? []
                    if let fields {
                        notice = fields.isEmpty ? "This contact has no name, organization, phone number, or email to choose. Try another contact." : nil
                    }
                    sheet = nil
                }
            case .event:
                OrganizerEventEditor { result in notice = result; sheet = nil }
                    .interactiveDismissDisabled() // The native editor owns Save and Cancel.
            }
        }
        .navigationDestination(isPresented: $showFields) {
            List {
                OrganizerSelection(rows: contactFields, hint: "Select each field you want to include. Nothing is selected by default.", close: close)
            }.folioForm()
            .navigationTitle("Contact fields")
        }
        .onChange(of: showFields) { _, showing in if !showing { contactFields = [] } }
    }
}

struct OrganizerChoice: Identifiable, Sendable {
    // Local identity also distinguishes two occurrences of the same recurring event.
    let id = UUID()
    let title: String
    let detail: String
    let text: String

    static func selectedText(in rows: [Self], ids: Set<UUID>) -> String {
        rows.filter { ids.contains($0.id) }.map(\.text).joined(separator: "\n")
    }
}

private struct OrganizerSelection: View {
    let rows: [OrganizerChoice]
    let hint: String
    let close: () -> Void
    @State private var selected = Set<UUID>()

    var body: some View {
        Section {
            ForEach(rows) { row in
                Toggle(isOn: Binding(get: { selected.contains(row.id) }, set: { included in
                    if included { selected.insert(row.id) } else { selected.remove(row.id) }
                })) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: row.title)
                        if !row.detail.isEmpty { Text(verbatim: row.detail).font(.footnote).foregroundStyle(.secondary) }
                    }
                }
            }
        } header: { Text(hint).textCase(nil) }
        Section {
            NavigationLink {
                OrganizerPreview(text: OrganizerChoice.selectedText(in: rows, ids: selected), close: close)
                    .id(selected) // A changed selection must never reopen the previous edited text.
            } label: { Text("Review selected text (\(selected.count))") }
            .disabled(selected.isEmpty)
        }
    }
}

private struct OrganizerPreview: View {
    @EnvironmentObject private var studio: Studio
    @State private var text: String
    @State private var failure: String?
    let close: () -> Void

    init(text: String, close: @escaping () -> Void) {
        _text = State(initialValue: text)
        self.close = close
    }

    var body: some View {
        Form {
            Section {
                TextEditor(text: $text).frame(minHeight: 160).accessibilityLabel("Text to add to draft")
            } header: { Text("Edit selected text") } footer: {
                Text("Only the text above will be added. Go back to leave your draft unchanged.")
            }
            Button("Add to draft") {
                do { try studio.appendDeviceText(text); close() }
                catch { failure = error.localizedDescription }
            }
            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if let failure { Text(failure).foregroundStyle(.secondary) }
        }.folioForm()
        .navigationTitle("Review text")
    }
}

private struct OrganizerEventWindow: View {
    let close: () -> Void
    @State private var day = Date()

    var body: some View {
        Form {
            Section {
                DatePicker("Starting on", selection: $day, displayedComponents: .date)
                NavigationLink("Show events for 7 days") {
                    OrganizerLoadedList(title: "Calendar events", load: { try await OrganizerStore().events(starting: day) }) { rows in
                        if rows.isEmpty {
                            Text("No events in these seven days. Go back and choose another start date.")
                        } else {
                            OrganizerSelection(rows: rows, hint: "Select events to include their titles and times.", close: close)
                        }
                    }
                }
            } footer: {
                Text("Showing events needs Full Access to Calendars. Permuse reads just the seven days you choose.")
            }
        }.folioForm()
        .navigationTitle("Calendar window")
    }
}

private struct OrganizerReminderLists: View {
    let creating: Bool
    let close: () -> Void
    @State private var store = OrganizerStore()
    @State private var notice: String?

    var body: some View {
        OrganizerLoadedList(title: "Reminder lists", load: { try await store.reminderLists(writableOnly: creating) }) { lists in
            if let notice { Text(notice).foregroundStyle(.secondary) }
            if lists.isEmpty {
                Text(creating ? "No writable lists. Create a list in Reminders, then try again." : "No reminder lists available. Add a list in Reminders, then try again.")
            } else {
                Section(creating ? "Save a new reminder in" : "Show incomplete reminders in") {
                    ForEach(lists) { list in
                        NavigationLink {
                            if creating {
                                OrganizerReminderForm(list: list, store: store) { notice = $0 }
                            } else {
                                OrganizerLoadedList(title: list.title, load: { try await store.reminders(in: list.id) }) { rows in
                                    if rows.isEmpty {
                                        Text("No incomplete reminders in this list. Go back to choose another list.")
                                    } else {
                                        OrganizerSelection(rows: rows, hint: "Select reminders to include their titles and due dates.", close: close)
                                    }
                                }
                            }
                        } label: {
                            VStack(alignment: .leading) {
                                Text(verbatim: list.title)
                                Text(verbatim: list.source).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }
}

/// Mounted only after the user opens the corresponding read action. Results live in this destination.
private struct OrganizerLoadedList<Value, Rows: View>: View {
    let title: String
    let load: () async throws -> Value
    @ViewBuilder let rows: (Value) -> Rows
    @State private var value: Value?
    @State private var failure: String?
    @State private var attempt = 0

    var body: some View {
        List {
            if let value { rows(value) }
            else if let failure {
                Text(failure)
                Button("Try again") { self.failure = nil; attempt += 1 }
            } else { ProgressView("Loading…") }
        }.folioForm()
        .navigationTitle(title)
        .task(id: attempt) {
            guard value == nil, failure == nil else { return }
            do {
                let result = try await load()
                try Task.checkCancellation()
                value = result
            } catch { if !Task.isCancelled { failure = error.localizedDescription } }
        }
    }
}

private struct OrganizerReminderForm: View {
    let list: OrganizerList
    let store: OrganizerStore
    let finish: (String) -> Void
    @State private var title = ""
    @State private var hasDueDate = false
    @State private var dueDate = Date()
    @State private var saving = false
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section {
                LabeledContent("List", value: list.title)
                TextField("Reminder title", text: $title, axis: .vertical)
                Toggle("Set due date", isOn: $hasDueDate)
                if hasDueDate { DatePicker("Due", selection: $dueDate) }
            }
            Section {
                Button(saving ? "Saving…" : "Save reminder") { save() }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || saving)
                Button("Cancel", role: .cancel) { finish("Reminder canceled. Nothing was saved."); dismiss() }
            } footer: { Text("Save adds this reminder to the selected list. Your chat draft stays unchanged.") }
            if let failure { Text(failure).foregroundStyle(.secondary) }
        }.folioForm()
        .disabled(saving)
        .navigationBarBackButtonHidden(saving)
        .navigationTitle("New reminder")
    }

    private func save() {
        guard !saving else { return }
        saving = true
        failure = nil
        let name = title, due = hasDueDate ? dueDate : nil
        Task { @MainActor in
            do {
                try await store.createReminder(title: name, due: due, in: list.id)
                finish("Reminder saved to \(list.title).")
                dismiss()
            } catch { saving = false; failure = error.localizedDescription }
        }
    }
}
