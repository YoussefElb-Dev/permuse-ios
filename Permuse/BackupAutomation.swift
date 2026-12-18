import SwiftUI
import UIKit

/// Mount only inside the unlocked RootView, never on the outer PrivacyGate.
struct BackupAutomationTrigger: ViewModifier {
    @EnvironmentObject private var studio: Studio
    @Environment(\.scenePhase) private var scenePhase
    private var active: Bool { scenePhase == .active && !studio.ephemeral && !studio.locked && !studio.recoveryNeeded }

    func body(content: Content) -> some View {
        content
            .task(id: active) { @MainActor in
                guard active else { return }
                do {
                    try await Task.sleep(for: .seconds(2))
                    while !Task.isCancelled {
                        BackupAutomation.shared.run(studio)
                        try await Task.sleep(for: .seconds(300))
                    }
                } catch { /* view left the active scene */ }
            }
            .onChange(of: active) { _, ready in if !ready { BackupAutomation.shared.suspend() } }
            .onChange(of: studio.privacyEpoch) { _, _ in BackupAutomation.shared.suspend() }
            .onChange(of: studio.projectPrivacy) { _, _ in BackupAutomation.shared.suspend() }
            .onDisappear { BackupAutomation.shared.suspend() }
    }
}

/// One scene and one active grant. Don't retain the passphrase or bookmark in UI state.
@MainActor final class BackupAutomation: ObservableObject {
    static let shared = BackupAutomation()
    struct Status {
        let project: UUID?, folder: String, sync: Bool, lastWrite: Date?
    }
    @Published private(set) var status: Status?
    @Published private(set) var pending = [String]()
    @Published private(set) var message = ""
    @Published private(set) var busy = false
    @Published private(set) var unreadable = false
    private var task: Task<Void, Never>?
    private var generation = UUID()

    static var foreground: Bool {
        !RequestPolicy.localOnly && UIApplication.shared.applicationState == .active && UIApplication.shared.isProtectedDataAvailable
    }

    func suspend() {
        task?.cancel(); task = nil; generation = UUID(); busy = false
        status = nil; pending = []; message = ""; unreadable = false
    }

    private func show(_ config: BackupSettings, studio: Studio) {
        status = Status(project: config.grant.project,
                        folder: studio.canAccess(config.grant.project) ? config.grant.label : "Locked folder",
                        sync: config.sync, lastWrite: config.lastWrite)
        unreadable = false
    }

    private func load(_ studio: Studio) -> BackupSettings? {
        guard Self.foreground, !studio.ephemeral, !studio.locked, !studio.recoveryNeeded else { return nil }
        do {
            guard let config = try BackupSettingsStore(disk: studio.disk).load() else { suspend(); return nil }
            show(config, studio: studio)
            return config
        } catch {
            suspend(); unreadable = true; message = "Settings unavailable. Unlock this phone or forget the folder and reconnect."
            return nil
        }
    }

    func refresh(_ studio: Studio) { _ = load(studio) }

    func enable(_ studio: Studio, review: BackupReview, grant: DriveGrant, passphrase: String, sync: Bool) throws {
        guard Self.foreground, !studio.ephemeral else { throw BackupFailure.unavailable }
        let store = BackupSettingsStore(disk: studio.disk)
        guard try store.load() == nil else { throw BackupFailure.staleReview }
        let config = try BackupSettings(grant: grant, passphrase: passphrase, sync: sync,
                                        protected: review.scope.project?.protected ?? false)
        try studio.authorizeBackup(review, project: grant.project, protected: config.protected)
        try store.save(config)
        run(studio)
    }

    func disable(_ studio: Studio) {
        suspend()
        do {
            try BackupSettingsStore(disk: studio.disk).disable()
            message = "Disconnected. Existing encrypted files remain in Files."
        } catch { unreadable = true; message = "Could not confirm removal. Unlock the phone and retry." }
    }

    private func check(_ id: UUID, studio: Studio, config: BackupSettings) throws {
        guard id == generation, Self.foreground, !studio.locked, !studio.ephemeral, !studio.recoveryNeeded,
              studio.canAccess(config.grant.project),
              (config.grant.project.map { studio.projectPrivacy.protectedProjects.contains($0) } ?? false) == config.protected,
              try BackupSettingsStore(disk: studio.disk).load()?.grant == config.grant else {
            throw BackupFailure.staleReview
        }
    }

    func run(_ studio: Studio, force: Bool = false) {
        guard !busy, let config = load(studio) else { return }
        let id = UUID(); generation = id; busy = true; message = "Checking folder…"
        task = Task {
            defer { if id == generation { busy = false; task = nil } }
            do {
                try check(id, studio: studio, config: config)
                let review = try studio.reviewBackup(project: config.grant.project)
                let result = try await Self.exchange(config, scope: review.scope, force: force) {
                    try self.check(id, studio: studio, config: config)
                    try studio.authorizeBackup(review, project: config.grant.project, protected: config.protected)
                }
                try check(id, studio: studio, config: config)
                if result.wrote {
                    try BackupSettingsStore(disk: studio.disk).save(result.settings)
                    show(result.settings, studio: studio)
                }
                pending = result.pending
                message = result.wrote ? "Encrypted snapshot saved to Files." : "Saved content unchanged."
                if result.scanFailed { message += " Could not check incoming snapshots. Check folder access and size." }
            } catch {
                guard id == generation else { return }
                pending = []
                message = "Check incomplete. Unlock the workspace, finish saving and check Files access and storage. If protection changed, reconnect."
            }
        }
    }

    private struct Exchange {
        var settings: BackupSettings
        var pending = [String]()
        var wrote = false, scanFailed = false
    }

    /// Keep provider coordination, PBKDF2 and large ciphertext off the UI thread.
    private nonisolated static func exchange(_ config: BackupSettings, scope: BackupScope, force: Bool,
                                             authorize: @MainActor () throws -> Void) async throws -> Exchange {
        var result = Exchange(settings: config)
        let snapshot = try BackupFolder.prepare(scope, passphrase: config.passphrase,
                                                previous: force ? nil : config.lastDigest, sync: config.sync)
        try BackupFolder.using(config.grant) { root in
            if let snapshot {
                try BackupFolder.write(snapshot, root: root) {
                    // The provider may have blocked for a long time. Recheck consent,
                    // locks and the reviewed library at the actual write boundary.
                    try DispatchQueue.main.sync { try MainActor.assumeIsolated { try authorize() } }
                }
                result.settings.lastDigest = snapshot.digest
                result.settings.lastWrite = Date()
                result.settings.remember(snapshot.name)
                result.wrote = true
            }
            if config.sync {
                try Task.checkCancellation()
                do { result.pending = try BackupFolder.pending(root: root, handled: result.settings.handled) }
                catch { result.scanFailed = true }
            }
        }
        return result
    }

    struct Incoming {
        let name: String, grantID: UUID, review: RestoreReview
    }

    func preview(_ name: String, studio: Studio, destination: UUID?) async throws -> Incoming {
        guard !busy, pending.contains(name), let config = load(studio), config.sync else { throw BackupFailure.unavailable }
        let id = UUID(); generation = id; busy = true
        defer { if id == generation { busy = false } }
        try check(id, studio: studio, config: config)
        let scope = try await Self.read(name, config: config)
        try Task.checkCancellation()
        try check(id, studio: studio, config: config)
        return Incoming(name: name, grantID: config.grant.id,
                        review: try studio.reviewRestore(scope, destination: destination))
    }

    private nonisolated static func read(_ name: String, config: BackupSettings) async throws -> BackupScope {
        try BackupFolder.using(config.grant) { try BackupFolder.open(name, root: $0, passphrase: config.passphrase) }
    }

    func authorizeImport(_ item: Incoming, studio: Studio) throws {
        guard !busy, pending.contains(item.name), let config = load(studio), config.sync,
              item.grantID == config.grant.id else { throw BackupFailure.staleReview }
        try check(generation, studio: studio, config: config)
    }

    func acknowledge(_ name: String, studio: Studio) throws {
        guard !busy, pending.contains(name), var config = load(studio), config.sync else { throw BackupFailure.staleReview }
        try check(generation, studio: studio, config: config)
        config.remember(name)
        try BackupSettingsStore(disk: studio.disk).save(config)
        pending.removeAll { $0 == name }
    }
}
