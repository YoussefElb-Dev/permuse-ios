import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var studio: Studio
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppMotion private var motion
    @State private var query = ""
    @State private var renameID: UUID?
    @State private var title = ""
    @State private var deleteID: UUID?

    private var items: [ChatThread] {
        studio.visibleThreads.filter { t in
            query.isEmpty || t.title.localizedCaseInsensitiveContains(query) || ModelName.matches(t.route.model, query: query) ||
                t.messages.contains { $0.text.localizedCaseInsensitiveContains(query) }
        }.sorted { $0.updated > $1.updated }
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
            if matches.isEmpty {
                emptyShelf.listRowBackground(Ink.surface).listRowSeparator(.hidden)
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
        .searchable(text: $query, prompt: "Search conversations")
        .toolbar { ToolbarItem(placement: .topBarTrailing) {
            Button { withAnimation(motion.selection) { studio.newChat() } } label: {
                Image(systemName: "square.and.pencil").foregroundStyle(Ink.accent)
            }.accessibilityLabel("New conversation")
        } }
        .alert("Rename conversation", isPresented: Binding(get: { renameID != nil }, set: { if !$0 { renameID = nil } })) {
            TextField("Title", text: $title)
            Button("Save") { if let id = renameID { studio.rename(id, to: title) } }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete this conversation?", isPresented: Binding(get: { deleteID != nil }, set: { if !$0 { deleteID = nil } }), titleVisibility: .visible) {
            Button("Delete conversation", role: .destructive) { if let id = deleteID { studio.deleteThread(id) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This removes the transcript from this iPhone. It cannot be undone.") }
    }

    private func masthead(count: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Conversation index", systemImage: "books.vertical").font(.subheadline.weight(.medium)).foregroundStyle(Ink.accent)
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
            Text(studio.locked ? "Library unavailable" : (query.isEmpty ? "No conversations yet" : "No matches"))
                .font(.system(.title2, design: .serif)).foregroundStyle(Ink.paper)
            Text(studio.locked ? "Unlock this iPhone and reopen Permuse to read your conversations." :
                    (query.isEmpty ? "Send a message and the conversation will appear here." : "Try another title, model, or phrase."))
                .font(.body).foregroundStyle(Ink.muted)
            if query.isEmpty { Button("Go to chat") { studio.tab = .chat }.frame(minHeight: 44) }
            else { Button("Clear search") { query = "" }.frame(minHeight: 44) }
        }.padding(.vertical, 12).tint(Ink.accent)
    }

    private func conversation(_ thread: ChatThread) -> some View {
        let isCurrent = studio.library.lastThread == thread.id
        return Button { withAnimation(motion.selection) { studio.open(thread.id) } } label: {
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
            Button("Delete", role: .destructive) { deleteID = thread.id }
        }
    }

    private func beginRename(_ thread: ChatThread) { title = thread.title; renameID = thread.id }
}
