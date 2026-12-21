import SwiftUI
import UniformTypeIdentifiers

@MainActor struct BackupFolderPanel: View {
    @EnvironmentObject private var studio: Studio
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var automation = BackupAutomation.shared
    @State private var project: UUID?
    @State private var grant: DriveGrant?
    @State private var picking = false
    @State private var sync = false
    @State private var pass = ""
    @State private var confirm = ""
    @State private var message = ""
    @State private var outgoing: BackupReview?
    @State private var incoming: BackupAutomation.Incoming?
    @State private var reading: Task<Void, Never>?

    var body: some View {
        Form {
            if let status = automation.status {
                connected(status)
            } else if automation.unreadable {
                Button("Forget folder and key", role: .destructive) { automation.disable(studio) }
            } else {
                setup
            }
            if !message.isEmpty { Text(message) }
            if !automation.message.isEmpty { Text(automation.message) }
            Section("How it works") {
                Text("Checks for saved changes when active and about every five minutes while open and unlocked. No scheduled background runs. Locked projects, unsaved changes, active requests or unavailable folders may delay backups.")
                Text("The Files provider can see file sizes and dates and may upload or share encrypted files. Delivery depends on that provider. Use a dedicated trusted folder. Old versions are never deleted automatically; manage storage in Files.")
                Text(BackupScope.exclusions)
            }
        }
        .navigationTitle("Automatic backups")
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            guard phase == .active else { return }
            grant = nil; invalidate()
            guard case .success(let url) = result else { return }
            do { grant = try DriveAccess.makeGrant(url, project: project) }
            catch { message = "Choose a folder that grants ongoing Files access." }
        }
        .onAppear { if phase == .active { automation.refresh(studio) } }
        .onChange(of: phase) { _, next in
            if next == .active { automation.refresh(studio) } else { clear() }
        }
        .onChange(of: project) { _, _ in grant = nil; invalidate() }
        .onChange(of: sync) { _, _ in invalidate() }
        .onChange(of: pass) { _, _ in invalidate() }
        .onChange(of: confirm) { _, _ in invalidate() }
        .onChange(of: studio.privacyEpoch) { _, _ in clear() }
        .onChange(of: studio.projectPrivacy) { _, _ in clear() }
        .onDisappear { clear() }
    }

    private var setup: some View {
        Section("Off • select one workspace") {
            workspace
            Button(grant?.label ?? "Choose folder in Files") { picking = true }
            Toggle("Shared folder sync", isOn: $sync)
            if sync {
                Text("Choose the same shared folder and passphrase on each device. Each publishes full snapshots. Review other versions here before importing copies. No live merge, deletion sync or automatic import.")
            }
            SecureField("New passphrase (12+ characters)", text: $pass)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField("Confirm passphrase", text: $confirm)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Preview automatic backup") {
                invalidate()
                do { outgoing = try studio.reviewBackup(project: project) }
                catch { message = "Cannot preview. Unlock this workspace, finish saving and check attachment sizes." }
            }.disabled(phase != .active || grant == nil || pass.count < 12 || pass.utf8.count > 1024 || !pass.utf8.elementsEqual(confirm.utf8))
            if let outgoing, let grant {
                summary(outgoing.scope)
                Text("Allow current and future saved chats, drafts, instructions and attachments in this workspace to be written encrypted to ‘\(grant.label)’? Sensitive content is not redacted. The passphrase and folder access are encrypted locally with a device-only Keychain key. Keep your own copy of the passphrase.")
                Button(sync ? "Enable backups and shared folder sync" : "Enable automatic backups") {
                    guard phase == .active, pass.utf8.elementsEqual(confirm.utf8) else { return }
                    do {
                        try automation.enable(studio, review: outgoing, grant: grant, passphrase: pass, sync: sync)
                        clear()
                    } catch { invalidate(); message = "Could not enable. Check your passphrase and preview again." }
                }
                Button("Cancel setup", role: .cancel) { clear() }
            }
        }
    }

    private var workspace: some View {
        Picker(automation.status == nil ? "Include workspace" : "Import copies into", selection: $project) {
            Text(automation.status == nil ? "Unassigned chats" : "New project or unassigned chats").tag(nil as UUID?)
            ForEach(studio.bench.desks) { desk in Text(desk.name).tag(Optional(desk.id)) }
        }
    }

    @ViewBuilder private func connected(_ status: BackupAutomation.Status) -> some View {
        Section(status.sync ? "Shared folder sync on" : "Automatic backups on") {
            Text(verbatim: status.folder)
            Text(studio.bench.desks.first(where: { $0.id == status.project })?.name ?? (status.project == nil ? "Unassigned chats" : "Workspace unavailable"))
            if let date = status.lastWrite { Text("Last save to Files: \(date.formatted())") }
            else { Text("No confirmed save to this folder yet.") }
            Button("Check for changes") { automation.run(studio) }.disabled(automation.busy || incoming != nil)
            Button("Write a new snapshot now") { automation.run(studio, force: true) }.disabled(automation.busy || incoming != nil)
            Button("Turn off and forget folder and key", role: .destructive) { clear(); automation.disable(studio) }
            Text("Turning off does not delete existing files or recall a write already started.")
        }
        if status.sync, studio.canAccess(status.project) {
            Section("Incoming snapshots (\(automation.pending.count))") {
                workspace
                Text("Choose an unlocked protected project for protected snapshots. Imports always create copies. Copies added to your backup workspace will be included in its next snapshot.")
                if let incoming {
                    summary(incoming.review.scope)
                    Text("Existing chat IDs in common: \(incoming.review.conflictingThreads). No existing chats, attachments, locks or project settings will be overwritten. Providers remain disconnected. Previously copied chats may appear again.")
                    Button("Import reviewed copies") { resolve(incoming, importCopies: true) }.disabled(automation.busy)
                    Button("Keep local • dismiss this snapshot") { resolve(incoming, importCopies: false) }.disabled(automation.busy)
                    Button("Cancel review", role: .cancel) { invalidate() }
                } else {
                    ForEach(automation.pending.prefix(20), id: \.self) { name in
                        Button("Review version \(String(name.suffix(14).prefix(8)))") { preview(name) }.disabled(automation.busy)
                    }
                    if automation.pending.count > 20 { Text("Showing 20 at a time. Dismiss or import to see older versions.") }
                }
            }
        }
    }

    @ViewBuilder private func summary(_ scope: BackupScope) -> some View {
        if let desk = scope.project { Text(verbatim: desk.name) }
        Text("\(scope.threads.count) chats · \(scope.threads.reduce(0) { $0 + $1.messages.count }) messages · \(scope.blobs.count) attachments")
        ForEach(scope.threads, id: \.id) { thread in
            VStack(alignment: .leading) {
                Text(verbatim: thread.title)
                Text(thread.updated.formatted()).font(.caption)
            }
        }
    }

    private func invalidate() {
        reading?.cancel(); reading = nil; outgoing = nil; incoming = nil; message = ""
    }
    private func clear() {
        invalidate(); picking = false; grant = nil; pass = ""; confirm = ""; sync = false; project = nil
    }
    private func preview(_ name: String) {
        invalidate()
        reading = Task { @MainActor in
            do {
                let review = try await automation.preview(name, studio: studio, destination: project)
                guard !Task.isCancelled, phase == .active else { return }
                incoming = review
            } catch {
                if !Task.isCancelled { message = "Cannot authenticate or preview. Check the shared passphrase, file and destination. Nothing was imported." }
            }
        }
    }
    private func resolve(_ item: BackupAutomation.Incoming, importCopies: Bool) {
        let name = item.name
        guard phase == .active, automation.pending.contains(name), BackupAutomation.foreground else { invalidate(); return }
        do { try automation.authorizeImport(item, studio: studio) }
        catch { invalidate(); message = "Folder changed. Check again."; return }
        if importCopies {
            do { try studio.restoreCopies(item.review, active: { phase == .active && BackupAutomation.foreground }) }
            catch { invalidate(); message = "Not imported. Review the snapshot and destination again."; return }
        }
        invalidate()
        do {
            try automation.acknowledge(name, studio: studio)
            message = !importCopies ? "Kept local chats. File remains in Files." : "Imported copies."
        } catch {
            message = !importCopies ? "Could not dismiss." : "Imported copies, but could not dismiss. Do not import again."
        }
    }
}
