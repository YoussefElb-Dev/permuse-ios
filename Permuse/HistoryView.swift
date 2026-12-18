import SwiftUI

struct HistoryView: View {
    var allowSearchShortcutFocus = true
    @EnvironmentObject private var studio: Studio
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppMotion private var motion
    @AppStorage("library.sortOrder") private var order = LibraryOrder.recent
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
        let shelves = Dictionary(grouping: matches) { Shelf($0.updated) }
        List {
            masthead(count: matches.count)
                .listRowBackground(Color.clear).listRowSeparator(.hidden)
            DisclosureGroup("Manage conversations") {
                NavigationLink("Archive") { ConversationShelfView(shelf: .archive) }
                NavigationLink("Recently Deleted") { ConversationShelfView(shelf: .trash) }
                NavigationLink("Storage") { ConversationStorageView() }
            }.listRowBackground(Ink.surface)
            filterBar.listRowBackground(Color.clear).listRowSeparator(.hidden)
            if matches.isEmpty {
                emptyShelf.listRowBackground(Ink.surface).listRowSeparator(.hidden)
            } else if order != .recent {
                ForEach(matches) { thread in conversation(thread) }
            } else {
                ForEach(Shelf.allCases, id: \.self) { shelf in
                    if let rows = shelves[shelf] {
                        Section {
                            ForEach(rows) { thread in conversation(thread) }
                        } header: {
                            Text(shelf.rawValue).font(.subheadline.weight(.semibold)).foregroundStyle(Ink.paper).textCase(nil)
                        }
                    }
                }
            }
        }
        .folioForm()
        .navigationTitle("Library").navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, isPresented: $searchPresented, prompt: "Search conversations")
        .onAppear { presentRequestedSearch() }
        .onChange(of: studio.focusLibrarySearch) { _, _ in presentRequestedSearch() }
        .onChange(of: studio.tab) { _, _ in presentRequestedSearch() }
        .accessibilityIdentifier("conversation-library")
        .toolbar { ToolbarItem(placement: .topBarTrailing) {
            Button { withAnimation(motion.selection) { studio.requestNewChat() } } label: {
                Image(systemName: "square.and.pencil").foregroundStyle(Ink.accent)
            }.accessibilityLabel("New conversation")
        } }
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
                    Label(hasFilters ? "Filters applied" : "Filter", systemImage: "line.3.horizontal.decrease.circle")
                        .font(.subheadline.weight(.medium)).frame(minHeight: 44).padding(.horizontal, 10)
                        .background(Ink.surface, in: Capsule())
                }.accessibilityIdentifier("library-filters")
                if hasFilters {
                    Button("Clear filters") {
                        selectedDate = "Any time"; selectedProvider = nil
                        selectedModel = nil; selectedLabel = nil
                    }.font(.subheadline).frame(minHeight: 44).padding(.horizontal, 10)
                }
            }
        }.scrollIndicators(.hidden)
    }

    private func masthead(count: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Conversations").font(.system(.largeTitle, design: .serif)).foregroundStyle(Ink.paper).accessibilityAddTraits(.isHeader)
            if !studio.locked {
                if query.isEmpty {
                    Text(count == 1 ? "1 conversation" : "\(count) conversations").foregroundStyle(Ink.muted)
                } else {
                    Text(count == 1 ? "1 search result" : "\(count) search results").foregroundStyle(Ink.muted)
                }
            }
        }.font(.subheadline).fixedSize(horizontal: false, vertical: true).padding(.vertical, 6)
    }

    private var emptyShelf: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: studio.locked ? "lock" : (query.isEmpty ? "book.closed" : "magnifyingglass"))
                .font(.title2).foregroundStyle(Ink.accent).accessibilityHidden(true)
            Text(studio.locked ? "Library unavailable" : (query.isEmpty && !hasFilters ? "No conversations yet" : "No matches"))
                .font(.system(.title2, design: .serif)).foregroundStyle(Ink.paper)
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
                VStack(alignment: .leading, spacing: 5) {
                    if isCurrent {
                        Label("Current conversation", systemImage: "bookmark.fill").font(.caption.weight(.semibold)).foregroundStyle(Ink.accent)
                    }
                    Text(verbatim: thread.title).font(.headline).foregroundStyle(Ink.paper)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    Text(verbatim: "\(thread.route.providerName) · \(ModelName.display(thread.route.model))")
                        .font(.subheadline).foregroundStyle(Ink.muted)
                    Text(thread.updated.formatted(date: .abbreviated, time: .shortened)).font(.footnote).foregroundStyle(Ink.muted)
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
                if !typeSize.isAccessibilitySize { Image(systemName: "chevron.right").font(.footnote.weight(.medium)).foregroundStyle(Ink.accent).accessibilityHidden(true) }
            }
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).padding(.vertical, 5).frame(minHeight: 44)
        }
        .buttonStyle(Press()).listRowBackground(Ink.surface)
        .accessibilityIdentifier("thread-\(thread.id.uuidString)").accessibilityHint("Opens this conversation")
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) { deleteID = thread.id } label: { Label("Delete", systemImage: "trash") }
            Button { beginRename(thread) } label: { Label("Rename", systemImage: "pencil") }.tint(Ink.raised)
        }
        .contextMenu {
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
