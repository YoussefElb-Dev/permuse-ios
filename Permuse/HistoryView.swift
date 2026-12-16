import SwiftUI
struct HistoryView: View {
    @EnvironmentObject var studio:Studio
    @State private var query = ""
    @State private var renameID: UUID?
    @State private var title = ""
    @State private var deleteID: UUID?
    private var items: [ChatThread] { studio.library.threads.filter { t in query.isEmpty || t.title.localizedCaseInsensitiveContains(query) || t.route.model.localizedCaseInsensitiveContains(query) || t.messages.contains { $0.text.localizedCaseInsensitiveContains(query) } }.sorted { $0.updated > $1.updated } }
    var body: some View {
        List {
            Intro(index:"02   /   Archive",title:"Library",detail:"Your conversations, saved on this iPhone.").listRowInsets(EdgeInsets(top:10,leading:20,bottom:18,trailing:20)).listRowSeparator(.hidden).listRowBackground(Ink.canvas)
            if items.isEmpty {
                VStack(alignment:.leading,spacing:15) { Image(systemName:"books.vertical").font(.title2).foregroundStyle(Ink.accent); Text(query.isEmpty ? "No conversations yet" : "No matches").font(.headline); Text(query.isEmpty ? "Send a message and the conversation will appear here." : "Try another title, model, or phrase.").font(.subheadline).foregroundStyle(Ink.muted); if query.isEmpty { Button("Go to chat") { studio.tab = .chat }.frame(minHeight:44) } }.padding(.vertical,15).listRowSeparator(.hidden).listRowBackground(Ink.surface)
            } else { ForEach(items) { t in
                Button { studio.open(t.id) } label: { VStack(alignment:.leading,spacing:9) {
                    HStack(alignment:.firstTextBaseline) { Text(t.title).font(.headline).foregroundStyle(Ink.paper).lineLimit(2); Spacer(); Image(systemName:"chevron.right").font(.caption).foregroundStyle(Ink.muted) }
                    Text(preview(for:t)).font(.subheadline).foregroundStyle(Ink.muted).lineLimit(2)
                    Text("\(t.route.providerName) · \(t.updated.formatted(date:.abbreviated,time:.shortened))").font(.caption2).foregroundStyle(Ink.muted)
                }.padding(.vertical,8).frame(maxWidth:.infinity,alignment:.leading) }.buttonStyle(Press()).accessibilityIdentifier("thread-\(t.id.uuidString)").accessibilityHint("Opens this conversation").listRowBackground(Ink.surface)
                    .swipeActions(edge:.trailing,allowsFullSwipe:false) { Button(role:.destructive) { deleteID = t.id } label: { Label("Delete",systemImage:"trash") }; Button { title = t.title; renameID = t.id } label: { Label("Rename",systemImage:"pencil") }.tint(Ink.raised) }
                    .contextMenu { Button("Rename") { title = t.title; renameID = t.id }; Button("Delete",role:.destructive) { deleteID = t.id } }
            } }
        }.listStyle(.plain).scrollContentBackground(.hidden).background(Ink.canvas).foregroundStyle(Ink.paper)
        .navigationTitle("Library").navigationBarTitleDisplayMode(.inline).searchable(text:$query,prompt:"Search conversations")
        .toolbar { ToolbarItem(placement:.topBarTrailing) { Button { studio.newChat() } label: { Image(systemName:"square.and.pencil") }.accessibilityLabel("New conversation") } }
        .alert("Rename conversation",isPresented:Binding(get:{renameID != nil},set:{if !$0 {renameID = nil}})) { TextField("Title",text:$title); Button("Save") { if let id = renameID { studio.rename(id,to:title) } }; Button("Cancel",role:.cancel) {} }
        .confirmationDialog("Delete this conversation?",isPresented:Binding(get:{deleteID != nil},set:{if !$0 {deleteID = nil}}),titleVisibility:.visible) { Button("Delete conversation",role:.destructive) { if let id = deleteID { studio.deleteThread(id) } }; Button("Cancel",role:.cancel) {} } message:{ Text("This removes the transcript from this iPhone. It cannot be undone.") }
    }
    private func preview(for thread:ChatThread) -> String {
        guard let entry = thread.messages.last else { return "No messages yet" }
        let speaker: String
        if entry.role == .user { speaker = "You" }
        else {
            switch entry.state {
            case .complete: speaker = "Assistant"
            case .writing: speaker = "Assistant · Replying"
            case .stopped: speaker = "Assistant · Stopped"
            case .failed: speaker = "Assistant · Failed"
            }
        }
        var content = entry.text
        if content.isEmpty {
            content = entry.images.isEmpty ? "No response text" : "\(entry.images.count) photo\(entry.images.count == 1 ? "" : "s")"
        } else if !entry.images.isEmpty {
            content += " · \(entry.images.count) photo\(entry.images.count == 1 ? "" : "s")"
        }
        if entry.role == .assistant && entry.state != .complete, let note = entry.note, !note.isEmpty { content += " · " + note }
        return speaker + " · " + content
    }
}
