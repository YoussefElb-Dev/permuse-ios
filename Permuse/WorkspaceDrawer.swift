import SwiftUI

struct WorkspaceDrawer: View {
    @EnvironmentObject private var studio: Studio
    @State private var query = ""
    @FocusState private var searching: Bool
    @AppMotion private var motion
    let interactive: Bool
    let close: () -> Void
    let navigate: (Studio.Tab) -> Void

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var matches: [ChatThread] {
        studio.visibleThreads.filter { t in
            term.isEmpty || t.title.localizedCaseInsensitiveContains(term) || ModelName.matches(t.route.model, query: term) || t.messages.contains { $0.text.localizedCaseInsensitiveContains(term) }
        }.sorted { $0.updated > $1.updated }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                Seal(size: 25)
                Text("Permuse").font(.system(.title2, design: .serif)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button(action: close) { Image(systemName: "xmark").font(.subheadline).frame(width: 44, height: 44) }.accessibilityLabel("Close sidebar")
            }
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass").foregroundStyle(Ink.muted)
                TextField("Search chats", text: $query).focused($searching).submitLabel(.search).onSubmit { searching = false }.accessibilityIdentifier("drawer-search")
                if !query.isEmpty { Button { withAnimation(motion.feedback) { query = "" } } label: { Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44).contentTransition(motion.glyph) }.accessibilityLabel("Clear search").transition(motion.appear) }
            }.padding(.leading, 13).frame(minHeight: 44).background(Ink.raised, in: RoundedRectangle(cornerRadius: 14))
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if term.isEmpty {
                        Button { studio.newChat(); close() } label: {
                            Label("New chat", systemImage: "square.and.pencil").font(.headline).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).frame(minHeight: 46).foregroundStyle(Ink.canvas).background(Ink.accent, in: RoundedRectangle(cornerRadius: 14))
                        }.padding(.vertical, 6)
                        nav("Images", "photo.on.rectangle", .images).accessibilityIdentifier("drawer-images")
                        nav("Explore tools", "square.grid.2x2", .explore).accessibilityIdentifier("drawer-explore")
                        nav("Library", "books.vertical", .library).accessibilityIdentifier("drawer-library")
                        nav("Providers", "slider.horizontal.3", .providers)
                        Divider().padding(.vertical, 7)
                    }
                    let items = matches
                    if items.isEmpty {
                        Text(term.isEmpty ? "No chats yet" : "No matching chats").font(.headline).padding(.top, 12)
                        Text(term.isEmpty ? "Start a chat above. Your conversations will appear here." : "Try a title, model, or phrase from a message.").font(.subheadline).foregroundStyle(Ink.muted)
                    } else { conversationRows(items) }
                }.padding(.horizontal, 2).padding(.bottom, 8).animation(motion.selection,value:term)

            }.scrollDismissesKeyboard(.interactively)
        }.padding(.horizontal, 16).padding(.top, 2).frame(maxHeight: .infinity, alignment: .top)
            .buttonStyle(Press()).foregroundStyle(Ink.paper).accessibilityAction(.escape, close)
            .onChange(of: interactive) { _, ready in if !ready { searching = false } }
            .animation(motion.feedback,value:studio.library.lastThread)

    }

    private func nav(_ title: String, _ symbol: String, _ tab: Studio.Tab) -> some View {
        Button { navigate(tab) } label: {
            HStack(spacing: 12) { Image(systemName: symbol).foregroundStyle(Ink.muted).frame(width: 24); Text(title); Spacer(); Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Ink.muted) }.padding(.horizontal, 8).frame(minHeight: 44)
        }
    }
    private func heading(_ title: String) -> some View {
        Text(title).font(.caption.weight(.semibold)).foregroundStyle(Ink.muted).accessibilityAddTraits(.isHeader).padding(.leading, 8).padding(.top, 12)
    }
    @ViewBuilder private func conversationRows(_ items: [ChatThread]) -> some View {
        let grouped = term.isEmpty
        let pinned = grouped ? items.filter { $0.pinned == true } : []
        let remaining = grouped ? items.filter { $0.pinned != true } : items
        ForEach(pinned + remaining) { t in
            if t.id == pinned.first?.id { heading("Pinned") }
            if t.id == remaining.first?.id { heading(grouped ? "Recent" : "Matches") }
            conversationRow(t)
        }
    }
    private func conversationRow(_ t: ChatThread) -> some View {
        HStack(spacing: 0) {
            Button { guard interactive else { return }; studio.open(t.id); close() } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(t.title).font(.body.weight(.medium)).lineLimit(2)
                    Text(ModelName.display(t.route.model)).font(.caption).foregroundStyle(Ink.muted).lineLimit(1)
                }.padding(.vertical, 7).frame(maxWidth: .infinity, alignment: .leading).frame(minHeight: 44)
            }.accessibilityIdentifier("drawer-thread-" + t.id.uuidString)
            Button { guard interactive else { return }; studio.togglePin(t.id) } label: {
                Image(systemName: t.pinned == true ? "pin.fill" : "pin")
                    .font(.subheadline).foregroundStyle(t.pinned == true ? Ink.accent : Ink.muted)
                    .frame(width: 44, height: 44).contentShape(Rectangle()).contentTransition(motion.glyph).animation(motion.feedback,value:t.pinned)
            }.accessibilityLabel(t.pinned == true ? "Unpin chat" : "Pin chat")
                .accessibilityIdentifier("drawer-pin-" + t.id.uuidString).accessibilityValue(t.title)
        }.padding(.leading, 8).background(studio.library.lastThread == t.id ? Ink.raised : .clear, in: RoundedRectangle(cornerRadius: 12))
    }
}
