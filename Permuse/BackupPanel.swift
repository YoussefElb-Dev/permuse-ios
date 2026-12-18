import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct BackupPanel: View {
    @EnvironmentObject private var studio: Studio
    @Environment(\.scenePhase) private var phase
    @State private var destination: UUID?
    @State private var pass = ""
    @State private var confirm = ""
    @State private var message = ""
    @State private var writing = true
    @State private var importing = false
    @State private var exporting = false
    @State private var exportReview: BackupReview?
    @State private var restoreReview: RestoreReview?
    @State private var selectedFile: URL?
    @State private var document: EncryptedDocument?

    var body: some View {
        Form {
            Section {
                NavigationLink("Automatic backups and shared folder sync") { BackupFolderPanel() }
            }
            Picker("Operation", selection: $writing) { Text("Back up").tag(true); Text("Restore copies").tag(false) }
                .pickerStyle(.segmented)
            Picker(writing ? "Include workspace" : "Restore destination", selection: $destination) {
                Text(writing ? "Saved chats without a project" : "New project or unassigned chats").tag(nil as UUID?)
                ForEach(studio.bench.desks) { desk in Text(desk.name).tag(Optional(desk.id)) }
            }
            Text(BackupScope.exclusions)
            Text("Only saved content is included. Message text, workspace instructions and attached files can themselves contain sensitive information. Backup does not redact their contents.")
            if !writing {
                Button(selectedFile?.lastPathComponent ?? "Choose encrypted backup in Files") { importing = true }
                Text("Existing chats are never replaced. A protected backup requires an existing protected project you have unlocked. When merging into an existing project, its name, instructions and lock stay unchanged.")
            }
            SecureField("Passphrase", text: $pass).textInputAutocapitalization(.never).autocorrectionDisabled()
            if writing { SecureField("Confirm passphrase (12+ characters)", text: $confirm).textInputAutocapitalization(.never).autocorrectionDisabled() }
            Button("Preview scope and destination") { preview() }
                .disabled(phase != .active || (writing ? (pass.count < 12 || pass != confirm) : (selectedFile == nil || pass.isEmpty)))
            if let scope = exportReview?.scope ?? restoreReview?.scope {
                Section("Review before continuing") {
                    Text("\(scope.threads.count) saved chats · \(scope.threads.reduce(0) { $0 + $1.messages.count }) messages · \(scope.blobs.count) distinct attachments")
                    Text("\(scope.threads.filter { $0.draft != nil || !$0.draftPhotos.isEmpty || $0.draftUpload != nil }.count) saved drafts")
                    ForEach(scope.threads, id: \.id) { t in Text(verbatim: t.title) }
                    if let review = restoreReview {
                        Text("Existing IDs in common: \(review.conflictingThreads). All chats and attachments are imported as copies. No provider connection is restored.")
                        Text("Destination: " + (studio.bench.desks.first(where: { $0.id == destination })?.name ?? scope.project.map { "New project: " + $0.name } ?? "Unassigned chats"))
                        Button("Import reviewed copies") { apply(review) }
                    } else {
                        Text("Destination: the location you select in the Files save dialog. Nothing is uploaded by Permuse.")
                        Button("Choose destination and save encrypted file") { export() }
                    }
                    Button("Cancel review", role: .cancel) { clear() }
                }
            }
            if !message.isEmpty { Text(message) }
        }
        .navigationTitle("Encrypted backups")
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            invalidate(); selectedFile = try? result.get()
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: .data, defaultFilename: "Permuse.pmbak") { result in
            clear(); if case .success = result { message = "Encrypted file saved." }
        }
        .onChange(of: destination) { _,_ in invalidate() }.onChange(of: writing) { _,_ in clear() }
        .onChange(of: pass) { _,_ in invalidate() }.onChange(of: confirm) { _,_ in invalidate() }
        .onChange(of: phase) { _,p in if p != .active { clear() } }
        .onChange(of: studio.privacyEpoch) { _,_ in clear() }.onDisappear { clear() }
    }
    private func invalidate() { exportReview = nil; restoreReview = nil; document = nil; message = "" }
    private func clear() { invalidate(); exporting = false; selectedFile = nil; pass = ""; confirm = "" }
    private func preview() {
        invalidate(); guard phase == .active else { return }
        do {
            if writing { exportReview = try studio.reviewBackup(project: destination) }
            else if let url = selectedFile {
                let accessed = url.startAccessingSecurityScopedResource(); defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                let file = try BackupScope.boundedFile(url, maximum: BackupEnvelope.maxFile)
                restoreReview = try studio.reviewRestore(file, passphrase: pass, destination: destination)
            }
        } catch { message = "Cannot preview. Check the passphrase, archive size, project access and destination. Nothing was imported." }
    }
    private func export() {
        guard phase == .active, let review = exportReview, pass == confirm else { return }
        do { document = EncryptedDocument(data: try studio.sealBackup(review, passphrase: pass)); exporting = true }
        catch { invalidate(); message = "Cannot export. Check the scope and preview again." }
    }
    private func apply(_ review: RestoreReview) {
        do { try studio.restoreCopies(review, active: { phase == .active }); clear(); message = "Imported copies. No provider was connected." }
        catch { invalidate(); message = "Import cancelled or unavailable. Preview again; existing chats were not replaced." }
    }
}
private struct EncryptedDocument: FileDocument {
    static let readableContentTypes = [UTType.data]
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { throw BackupFailure.unavailable }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
