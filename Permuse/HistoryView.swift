import SwiftUI

/// Never persist excerpts. Resolve the last completed reply only while the
/// corresponding unlocked list is visible, and never for protected projects.
struct ConversationSubtitle: View {
    let thread: ChatThread
    var compact = false
    @EnvironmentObject private var studio: Studio
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var type
    @AppStorage("library.replyPreviews") private var previews = false
    @AppStorage("privacy.shield") private var shield = false

    static func excerpt(in thread: ChatThread, permitted: Bool, protected: Bool) -> String? {
        guard permitted, !protected, thread.expiresAt.map({ $0 > Date() }) ?? true,
              let last = thread.messages.last, last.role == .assistant, last.state == .complete else { return nil }
        let text = last.text.prefix(120).split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return text.isEmpty ? nil : text
    }

    var body: some View {
        let allowed = previews && !shield && phase == .active && studio.canManageConversations
        let excerpt = Self.excerpt(in: thread, permitted: allowed, protected: studio.isProtectedConversation(thread))
        let model = ModelName.display(thread.route.model)
        Text(verbatim: excerpt ?? (compact ? model : "\(thread.route.providerName) · \(model)"))
            .font(compact ? .caption : .subheadline).foregroundStyle(Ink.muted)
            .lineLimit(type.isAccessibilitySize ? nil : (compact ? 1 : 2))
            .multilineTextAlignment(.leading).privacySensitive()
    }
}

struct HistoryView: View {
    var allowSearchShortcutFocus = true
    @EnvironmentObject private var studio: Studio
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppMotion private var motion
    @AppStorage("library.sortOrder") private var order = LibraryOrder.recent
    @AppStorage("library.replyPreviews") private var previews = false
    @AppStorage("privacy.shield") private var shield = false
    @State private var query = ""
    @State private var renameID: UUID?
    @State private var title = ""
    @State private var labelID: UUID?
    @State private var labels = ""
    @State private var deleteID: UUID?
    @State private var selectedDate = "Any time"
    @State private var selectedProvider: UUID?
    @State private var selectedModel: String?
    @State private var selectedLabel: String?
    @State private var searchPresented = false
    @State private var manager: ManagementPage?
    private enum ManagementPage: Hashable { case archive, trash, storage }

    private let dateFilters = ["Any time", "Today", "This week", "Earlier"]

    private var items: [ChatThread] {
        studio.visibleThreads.filter { t in
            let queryMatch = query.isEmpty || t.title.localizedCaseInsensitiveContains(query) ||
                ModelName.matches(t.route.model, query: query) || t.messages.contains { $0.text.localizedCaseInsensitiveContains(query) }
            let providerMatch = selectedProvider == nil || t.route.providerID == selectedProvider
            let modelMatch = selectedModel == nil || t.route.model == selectedModel
            let labelMatch = selectedLabel.map { (t.labels ?? []).contains($0) } ?? true
            let dateMatch: Bool
            switch selectedDate {
            case "Today": dateMatch = Calendar.current.isDateInToday(t.updated)
            case "This week": dateMatch = Calendar.current.dateInterval(of: .weekOfYear, for: .now)?.contains(t.updated) == true
            case "Earlier": dateMatch = Calendar.current.dateInterval(of: .weekOfYear, for: .now)?.contains(t.updated) != true
            default: dateMatch = true
            }
            return queryMatch && providerMatch && modelMatch && labelMatch && dateMatch
        }.sorted(by: order.precedes)
    }

    private var providers: [ChatRoute] {
        Dictionary(grouping: studio.visibleThreads.map(\.route), by: \.providerID)
            .compactMap { $0.value.first }.sorted { $0.providerName < $1.providerName }
    }
    private var models: [String] { Array(Set(studio.visibleThreads.map(\.route.model))).sorted() }
    private var availableLabels: [String] { Array(Set(studio.visibleThreads.flatMap { $0.labels ?? [] })).sorted() }
    private var hasFilters: Bool {
        selectedDate != "Any time" || selectedProvider != nil || selectedModel != nil || selectedLabel != nil
    }

    private enum Shelf: String, CaseIterable {
        case today = "Today", yesterday = "Yesterday", earlier = "Earlier"
        init(_ date: Date) {
            let calendar = Calendar.current
            if calendar.isDateInToday(date) { self = .today }
            else if calendar.isDateInYesterday(date) { self = .yesterday }
            else { self = .earlier }
        }
    }

    var body: some View {
        let matches = items
        let pinned = matches.filter { $0.pinned == true }
        let rest = matches.filter { $0.pinned != true }
        let shelves = Dictionary(grouping: rest) { Shelf($0.updated) }
        List {
            Section {
                filterBar.listRowBackground(Color.clear).listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
            } header: {
                if allowSearchShortcutFocus {
                    Text("Conversations").textCase(nil).font(.headline).foregroundStyle(Ink.paper)
                        .accessibilityAddTraits(.isHeader)
                }
            }
            if matches.isEmpty {
                emptyShelf.listRowBackground(Ink.surface).listRowSeparator(.hidden)
            } else {
                if !pinned.isEmpty {
                    Section("Pinned") { ForEach(pinned) { thread in conversation(thread) } }
                }
                if order != .recent {
                    if !rest.isEmpty {
                        Section(order.rawValue) { ForEach(rest) { thread in conversation(thread) } }
                    }
                } else {
                    ForEach(Shelf.allCases, id: \.self) { shelf in
                        if let rows = shelves[shelf] {
                            Section(shelf.rawValue) { ForEach(rows) { thread in conversation(thread) } }
                        }
                    }
                }
            }
        }
        .folioForm()
        .navigationTitle(allowSearchShortcutFocus ? "Library" : "Conversations")
        .navigationBarTitleDisplayMode(allowSearchShortcutFocus ? .large : .inline)
        .searchable(text: $query, isPresented: $searchPresented, prompt: "Search conversations")
        .onAppear { presentRequestedSearch() }
        .onChange(of: studio.focusLibrarySearch) { _, _ in presentRequestedSearch() }
        .onChange(of: studio.tab) { _, _ in presentRequestedSearch() }
        .accessibilityIdentifier("conversation-library")
        .navigationDestination(item: $manager) { page in
            switch page {
            case .archive: ConversationShelfView(shelf: .archive)
            case .trash: ConversationShelfView(shelf: .trash)
            case .storage: ConversationStorageView()
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    Button("Archive", systemImage: "archivebox") { manager = .archive }
                    Button("Recently Deleted", systemImage: "trash") { manager = .trash }
                    Button("Storage", systemImage: "internaldrive") { manager = .storage }
                    Divider()
                    if shield {
                        Label("Privacy Shield hides previews", systemImage: "eye.slash")
                    } else {
                        Toggle("Show reply previews in Library and sidebar", isOn: $previews)
                            .accessibilityIdentifier("library-reply-previews")
                    }
                } label: { Image(systemName: "ellipsis") }
                    .accessibilityLabel("Manage conversations").accessibilityIdentifier("manage-conversations")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { withAnimation(motion.selection) { studio.requestNewChat() } } label: {
                    Image(systemName: "square.and.pencil").foregroundStyle(Ink.accent)
                }.accessibilityLabel("New conversation")
            }
        }
        .alert("Rename conversation", isPresented: Binding(get: { renameID != nil }, set: { if !$0 { renameID = nil } })) {
            TextField("Title", text: $title)
            Button("Save") { if let id = renameID { studio.rename(id, to: title) } }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Conversation labels", isPresented: Binding(get: { labelID != nil }, set: { if !$0 { labelID = nil } })) {
            TextField("Work, Ideas, Follow up", text: $labels)
            Button("Save") { if let id = labelID { studio.setLabels(id, from: labels) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Separate labels with commas. Labels stay on this iPhone.") }
        .confirmationDialog("Delete this conversation?", isPresented: Binding(get: { deleteID != nil }, set: { if !$0 { deleteID = nil } }), titleVisibility: .visible) {
            Button("Delete conversation", role: .destructive) { if let id = deleteID { studio.moveToRecentlyDeleted(id) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Move to Recently Deleted. It stays on this phone until you restore or permanently delete it.") }
    }

    private var filterBar: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                Menu {
                    Picker("Sort conversations", selection: $order) {
                        ForEach(LibraryOrder.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Date", selection: $selectedDate) {
                        ForEach(dateFilters, id: \.self) { Text($0).tag($0) }
                    }
                    Picker("Provider", selection: $selectedProvider) {
                        Text("All providers").tag(nil as UUID?)
                        ForEach(providers, id: \.providerID) { Text($0.providerName).tag(Optional($0.providerID)) }
                    }
                    Picker("Model", selection: $selectedModel) {
                        Text("All models").tag(nil as String?)
                        ForEach(models, id: \.self) { Text(ModelName.display($0)).tag(Optional($0)) }
                    }
                    Picker("Label", selection: $selectedLabel) {
                        Text("All labels").tag(nil as String?)
                        ForEach(availableLabels, id: \.self) { Text($0).tag(Optional($0)) }
                    }
                } label: {
                    Label(hasFilters ? "Filters applied" : "Filter", systemImage: "line.3.horizontal.decrease")
                        .font(.subheadline.weight(.medium)).frame(minHeight: 44).padding(.horizontal, 16)
                        .floatingCapsule(interactive: true)
                }.accessibilityIdentifier("library-filters")
                quickFilter("Today", selected: selectedDate == "Today") {
                    selectedDate = selectedDate == "Today" ? "Any time" : "Today"
                }
                quickFilter("This week", selected: selectedDate == "This week") {
                    selectedDate = selectedDate == "This week" ? "Any time" : "This week"
                }
                if hasFilters {
                    Button("Clear filters") {
                        selectedDate = "Any time"; selectedProvider = nil
                        selectedModel = nil; selectedLabel = nil
                    }.font(.subheadline).frame(minHeight: 44).padding(.horizontal, 10)
                }
            }
        }.scrollIndicators(.hidden)
    }

    private func quickFilter(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(selected ? Ink.canvas : Ink.paper)
                .padding(.horizontal, Space.md).frame(minHeight: 40)
                .background(selected ? Ink.accent : Ink.surface, in: Capsule())
                .animation(motion.feedback, value: selected)
                .frame(minHeight: 44)
        }
        .buttonStyle(Press()).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var emptyShelf: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: studio.locked ? "lock" : (query.isEmpty ? "book.closed" : "magnifyingglass"))
                .font(.title2).foregroundStyle(Ink.accent).accessibilityHidden(true)
            Text(studio.locked ? "Library unavailable" : (query.isEmpty && !hasFilters ? "No conversations yet" : "No matches"))
                .font(.title3.weight(.semibold)).foregroundStyle(Ink.paper)
            Text(studio.locked ? "Unlock this iPhone and reopen Permuse to read your conversations." :
                    (hasFilters ? "Try changing or clearing your conversation filters." : query.isEmpty ? "Send a message and the conversation will appear here." : "Try another title, model, or phrase."))
                .font(.body).foregroundStyle(Ink.muted)
            if hasFilters {
                Button("Clear filters") {
                    selectedDate = "Any time"; selectedProvider = nil
                    selectedModel = nil; selectedLabel = nil
                }.frame(minHeight: 44)
            }
            if query.isEmpty {
                if !hasFilters && allowSearchShortcutFocus { Button("Go to chat") { studio.tab = .chat }.frame(minHeight: 44) }
            }
            else { Button("Clear search") { query = "" }.frame(minHeight: 44) }
        }.padding(.vertical, 12).tint(Ink.accent)
    }

    private func conversation(_ thread: ChatThread) -> some View {
        let isCurrent = studio.library.lastThread == thread.id
        return Button { withAnimation(motion.selection) { studio.requestOpen(thread.id) } } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                        Text(verbatim: thread.title).font(.body.weight(.semibold)).foregroundStyle(Ink.paper)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                        if !typeSize.isAccessibilitySize {
                            Spacer(minLength: 4)
                            Text(thread.updated, format: .dateTime.month(.abbreviated).day())
                                .font(.caption).foregroundStyle(Ink.muted).fixedSize()
                        }
                    }
                    ConversationSubtitle(thread: thread)
                    if typeSize.isAccessibilitySize {
                        Text(thread.updated.formatted(date: .abbreviated, time: .shortened)).font(.footnote).foregroundStyle(Ink.muted)
                    }
                    if studio.hasUnsentDraft(in: thread.id) {
                        Label("Unsent draft", systemImage: "pencil").font(.caption.weight(.semibold))
                    }
                    let unread = studio.unreadCount(in: thread.id)
                    if unread > 0 {
                        Text(unread == 1 ? "1 new message" : "\(unread) new messages").font(.caption2.weight(.semibold)).foregroundStyle(Ink.accent)
                    }
                    if let labels = thread.labels, !labels.isEmpty {
                        Text(labels.joined(separator: " · ")).font(.caption).foregroundStyle(Ink.accent).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if isCurrent { Image(systemName: "checkmark.circle.fill").foregroundStyle(Ink.accent).accessibilityLabel("Current conversation") }
                else if !typeSize.isAccessibilitySize { Image(systemName: "chevron.right").font(.footnote.weight(.medium)).foregroundStyle(Ink.accent).accessibilityHidden(true) }
            }
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).padding(.vertical, Space.sm).frame(minHeight: 44)
        }
        .buttonStyle(Press()).listRowBackground(isCurrent ? Ink.selectedSurface : Ink.surface)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .accessibilityIdentifier("thread-\(thread.id.uuidString)").accessibilityHint("Opens this conversation")
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) { deleteID = thread.id } label: { Label("Delete", systemImage: "trash") }
                .tint(.red)
            Button { beginRename(thread) } label: { Label("Rename", systemImage: "pencil") }.tint(Ink.raised)
        }
        .contextMenu {
            Button(thread.pinned == true ? "Unpin" : "Pin") { studio.togglePin(thread.id) }
            Button("Rename") { beginRename(thread) }
            Button("Archive") { studio.archiveConversation(thread.id) }
            if !studio.isProtectedConversation(thread) {
                Menu("Move to Recently Deleted after…") {
                    ForEach([1, 7, 30, 90], id: \.self) { days in
                        Button("\(days) days") {
                            studio.setConversationExpiry(thread.id, deadline: Calendar.current.date(byAdding: .day, value: days, to: Date()))
                        }
                    }
                    if let date = thread.expiresAt {
                        Button("Cancel expiry on " + date.formatted()) { studio.setConversationExpiry(thread.id, deadline: nil) }
                    }
                }
            }
            Button("Edit labels") { labels = (thread.labels ?? []).joined(separator: ", "); labelID = thread.id }
            Button("Delete", role: .destructive) { deleteID = thread.id }
        }
    }

    private func presentRequestedSearch() {
        guard allowSearchShortcutFocus, studio.tab == .library, studio.focusLibrarySearch else { return }
        studio.focusLibrarySearch = false
        searchPresented = true
    }
    private func beginRename(_ thread: ChatThread) { title = thread.title; renameID = thread.id }
}
