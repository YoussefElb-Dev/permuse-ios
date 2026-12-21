import SwiftUI

struct ConversationShelfView: View {
    @EnvironmentObject private var studio: Studio
    let shelf: ConversationShelf
    @State private var purge: UUID?
    var body: some View {
        List {
            let items = studio.visibleShelf(shelf)
            Text(shelf == .archive ? "Restore a conversation before including it in a backup." : "These chats are excluded from backups. They remain here until you restore or permanently delete them.").font(.footnote)
            if items.isEmpty { Text("No conversations here.") }
            ForEach(items) { item in
                Section {
                    Text(item.thread.title).font(.headline)
                    Text(item.movedAt.formatted()).font(.caption)
                    Button("Restore") { studio.restoreShelved(item.id) }
                    if shelf == .archive {
                        Button("Move to Recently Deleted", role: .destructive) { studio.moveToRecentlyDeleted(item.id, fromArchive: true) }
                    } else if !studio.isProtectedConversation(item.thread) {
                        Button("Permanently delete", role: .destructive) { purge = item.id }
                    } else { Text("Turn off project protection to permanently delete this chat.") }
                }
            }
        }.folioForm().navigationTitle(shelf.rawValue)
        .confirmationDialog("Delete permanently? This cannot be undone.", isPresented: Binding(get: { purge != nil }, set: { if !$0 { purge = nil } }), titleVisibility: .visible, presenting: purge) { id in
            Button("Permanently delete", role: .destructive) { studio.purgeDeleted(id) }
            Button("Cancel", role: .cancel) {}
        }
    }
}

struct ConversationStorageView: View {
    @EnvironmentObject private var studio: Studio
    @State private var report: ConversationStorageReport?
    var body: some View {
        List {
            if let report {
                Section("Local attachments") {
                    row("Photos", report.photoBytes); row("Files", report.uploadBytes); row("Drafts", report.draftBytes)
                    row("Unique total", report.logicalBytes)
                    if report.cleanupAvailable { row("Reclaimable from trash", report.reclaimableBytes) }
                    else { Text("Cleanup estimate unavailable during recovery or unsaved changes.") }
                    if report.unavailable > 0 { Text("Unavailable files: \(report.unavailable)") }
                    Text("Shared attachments count once. Protected projects are excluded. Sizes are logical, not guaranteed disk savings.").font(.caption)
                }
            } else { ProgressView() }
            NavigationLink("Review Recently Deleted") { ConversationShelfView(shelf: .trash) }
        }.folioForm().navigationTitle("Storage").task(id: studio.privacyEpoch) {
            report = nil
            guard studio.canManageConversations else { return }
            let disk = studio.disk, library = studio.library, protected = studio.projectPrivacy.protectedProjects
            let snapshot = await Task.detached { disk.storageReport(library, protected: protected) }.value
            if !Task.isCancelled { report = snapshot }
        }
    }
    private func row(_ name: String, _ bytes: Int64) -> some View {
        LabeledContent(name, value: ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
    }
}
