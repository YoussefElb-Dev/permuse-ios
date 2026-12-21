import SwiftUI

struct SharedFileInboxView: View {
    @EnvironmentObject private var studio: Studio
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var entries: [SharedInbox.FileEntry] = []
    @State private var importing: UUID?
    @State private var message: String?

    var body: some View {
        Section {
            ForEach(entries) { entry in
                Button { startImport(entry) } label: {
                    let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 12))
                    layout {
                        Label { Text(verbatim: entry.url.lastPathComponent).foregroundStyle(Ink.paper) } icon: {
                            Image(systemName: "doc").foregroundStyle(Ink.accent)
                        }
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if importing == entry.id { ProgressView().accessibilityLabel("Importing file") }
                        else { Text("Import").font(.subheadline.weight(.semibold)).foregroundStyle(Ink.accent) }
                    }.frame(minHeight: 44)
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
                Label { Text(verbatim: message).foregroundStyle(Ink.paper) } icon: {
                    Image(systemName: "exclamationmark.circle").foregroundStyle(Ink.accent)
                }
                    .font(.subheadline)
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
                    // Consume the shared original only after the library write succeeds.
                    guard !studio.locked, !studio.ephemeral else { throw CocoaError(.fileWriteNoPermission) }
                    try studio.commitSource(source)
                } catch {
                    try? FileManager.default.removeItem(at:SourceImport.location(source,folder:folder).deletingLastPathComponent())
                    throw error
                }
                try SharedInbox.removeFile(entry)
                scan()
            } catch { message = entry.url.lastPathComponent + ": " + error.localizedDescription }
        }
    }
}
