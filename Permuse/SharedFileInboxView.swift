import SwiftUI

struct SharedFileInboxView: View {
    @EnvironmentObject private var studio: Studio
    @State private var entries: [SharedInbox.FileEntry] = []
    @State private var importing: UUID?
    @State private var message: String?

    var body: some View {
        Section {
            ForEach(entries) { entry in
                Button { startImport(entry) } label: {
                    HStack {
                        Label(entry.url.lastPathComponent, systemImage: "doc")
                        Spacer()
                        if importing == entry.id { ProgressView() } else { Text("Import") }
                    }
                }
                .swipeActions {
                    Button("Remove", role: .destructive) {
                        do { try SharedInbox.removeFile(entry); scan() }
                        catch { message = error.localizedDescription }
                    }
                }
                .disabled(importing != nil || studio.locked || studio.ephemeral)
            }
            if let message {
                Text(message).font(.footnote).foregroundStyle(.red)
                Button("Refresh inbox") { scan() }
            }
        } header: {
            if !entries.isEmpty || message != nil { Text("Shared files") }
        }
        .onAppear { scan() }
    }

    private func scan() {
        do { entries = try SharedInbox.pendingFiles(); message = nil }
        catch { message = error.localizedDescription }
    }

    @MainActor private func startImport(_ entry: SharedInbox.FileEntry) {
        guard importing == nil, !studio.locked, !studio.ephemeral else { return }
        importing = entry.id
        message = nil
        let project = studio.thread?.project, folder = studio.disk.folder
        Task {
            defer { importing = nil }
            do {
                let source = try await Task.detached(priority: .userInitiated) {
                    try SourceImport.read(entry.url, project: project, folder: folder)
                }.value
                do {
                    // updateBench reports save failures via a notice. Confirm the write
                    // here before consuming the only pending inbox copy.
                    guard !studio.locked, !studio.ephemeral else { throw CocoaError(.fileWriteNoPermission) }
                    studio.updateBench { $0.files.append(source) }
                    try studio.disk.save(studio.library)
                } catch {
                    studio.deleteSource(source)
                    throw error
                }
                try SharedInbox.removeFile(entry)
                scan()
            } catch { message = entry.url.lastPathComponent + ": " + error.localizedDescription }
        }
    }
}
