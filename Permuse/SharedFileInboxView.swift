import SwiftUI
import UniformTypeIdentifiers

struct SharedFileInboxView: View {
    @EnvironmentObject private var studio: Studio
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var phase
    @StateObject private var photoImporter = ChatPhotoImporter()
    let close: () -> Void
    @State private var entries: [SharedInbox.FileEntry] = []
    @State private var importing: UUID?
    @State private var message: String?

    var body: some View {
        Section {
            ForEach(entries) { entry in
                let isImage = UTType(filenameExtension: entry.url.pathExtension)?.conforms(to: .image) == true
                VStack(alignment: .leading, spacing: 5) {
                    Label {
                        Text(verbatim: entry.url.lastPathComponent).font(.body.weight(.medium))
                            .foregroundStyle(Ink.paper).multilineTextAlignment(.leading)
                    } icon: {
                        Image(systemName: isImage ? "photo" : "doc").foregroundStyle(Ink.muted)
                    }
                    let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 18))
                    layout {
                        if isImage {
                            Button("Attach to chat") { attachPhoto(entry) }
                                .disabled(studio.availablePhotoSlots == 0 || !studio.pendingPhotoImports.isEmpty)
                                .accessibilityIdentifier("attach-shared-photo")
                        }
                        Button(isImage ? "Import to library" : "Import file") { startImport(entry) }
                        if importing == entry.id { ProgressView().accessibilityLabel("Importing file") }
                    }.font(.subheadline.weight(.medium)).buttonStyle(.borderless).frame(minHeight: 44)
                }
                .swipeActions {
                    Button("Remove", role: .destructive) {
                        do { try SharedInbox.removeFile(entry); scan() }
                        catch { message = error.localizedDescription }
                    }
                }
                .disabled(importing != nil || photoImporter.busy || studio.locked || studio.ephemeral)
            }
            if photoImporter.busy { ProgressView("Preparing photo…") }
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
        .onDisappear { photoImporter.cancel() }
        .onChange(of: phase) { _, next in if next == .background { photoImporter.cancel() } }
        .onChange(of: photoImporter.failure) { _, failure in if let failure { message = failure } }
    }

    private func scan() {
        do { entries = try SharedInbox.pendingFiles(); message = nil; studio.checkInbox() }
        catch { message = error.localizedDescription }
    }

    @MainActor private func attachPhoto(_ entry: SharedInbox.FileEntry) {
        guard importing == nil, !studio.ephemeral, phase == .active, studio.pendingPhotoImports.isEmpty else { return }
        do {
            let destination = try ChatPhotoImportTarget(studio: studio)
            message = nil
            photoImporter.files([entry.url], target: destination, studio: studio) {
                guard studio.persist() else {
                    message = "The photo is in the draft. The inbox copy stays until the draft can be saved."
                    return
                }
                do {
                    try SharedInbox.removeFile(entry)
                    scan()
                    close()
                } catch { message = "The photo was attached. The shared copy is still in the inbox." }
            }
        } catch { message = error.localizedDescription }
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
