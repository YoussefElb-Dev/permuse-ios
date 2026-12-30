import Foundation
import SwiftUI
import UIKit
import LocalAuthentication
import UserNotifications

private actor SetupChunkCounter {
    private(set) var count = 0
    func increment() { count += 1 }
}

@MainActor final class Studio: ObservableObject {
    enum Tab: Hashable { case chat, images, explore, library, providers }
    @Published private(set) var library: Library
    @Published var tab: Tab = .chat
    @Published var focusLibrarySearch = false
    @Published var assistantSheet: AssistantDestination?
    @Published var shieldApproval: ReviewedSend?
    private var inFlightDisclosure: SendDisclosure?
    @Published var queuedChats = Set((UserDefaults.standard.stringArray(forKey: "chat.outboxIDs") ?? []).compactMap { UUID(uuidString: $0) }) {
        didSet { if !ephemeral { UserDefaults.standard.set(queuedChats.map { $0.uuidString }, forKey: "chat.outboxIDs") } }
    }
    @Published var excludedTurnIDs = Set<UUID>()
    @Published var contextSummary: ChatContextSummary?
    @Published var includeInstructions = true
    @Published var autoLocationEnabled: Bool {
        didSet {
            guard !ephemeral else { return }
            preferences.set(autoLocationEnabled, forKey: Self.liveLocationKey)
            if !autoLocationEnabled {
                if resolvingLiveContext { stop() }
                liveContext.clearCache()
            }
        }
    }
    @Published private(set) var resolvingLiveContext = false
    @Published var imagePromptSeed: String?
    @Published var assistantInput: String?
    @Published var offlineRequest: OfflineRequest?
    var offlineCommand: OfflineCommand? { OfflineCommand.parse(draft) }
    var canRunOffline: Bool {
        !locked && !draftAttachmentsUnavailable && pendingPhotoImports.isEmpty &&
        library.lastThread == thread?.id && working == nil && !preparingBrief && offlineCommand != nil
    }
    var composerCommand: AssistantCommand? {
        guard !ephemeral, !locked, !draftAttachmentsUnavailable, working == nil, !preparingBrief,
              pendingPhotoImports.isEmpty, library.lastThread == thread?.id else { return nil }
        return AssistantCommand.parse(draft, hasAttachments: !draftPhotos.isEmpty || uploadDraft != nil)
    }
    lazy var skills = AssistantSkillsStore(folder:disk.folder.appendingPathComponent("AssistantSkills",isDirectory:true))
    private static let liveLocationKey = "chat.autoLiveLocation"
    private let preferences: UserDefaults
    private let liveContext: LiveContextProviding
    var pendingToolFromChat: AssistantDestination?
    private var deferredSheetAction: (() -> Void)?
    private var pendingShortcutData: Data?
    func showAssistant(_ destination: AssistantDestination) {
        if destination == .images { tab = .images } else { assistantSheet = destination }
    }
    func runCommand(_ command: AssistantCommand) {
        guard composerCommand == command else { return }
        guard changeDraft({
            drafts[draftKey] = nil
            draft = ""
            rememberSharedText()
        }) else { return }
        if command.destination == .images { imagePromptSeed = command.input } else { assistantInput = command.input }
        showAssistant(command.destination)
    }
    func deferUntilSheetDismiss(_ action: @escaping () -> Void) {
        deferredSheetAction = action
    }
    func runDeferredSheetAction() {
        let action = deferredSheetAction
        deferredSheetAction = nil
        action?()
    }
    @Published private(set) var working: UUID?
    @Published private(set) var scanning = Set<UUID>()
    @Published private(set) var discoveryNotes: [UUID:String] = [:]
    @Published var notice: String?
    @Published var pendingSearchJump: (threadID: UUID, entryID: UUID)?
    @Published private(set) var locked: Bool
    @Published private(set) var recoveryNeeded = false
    let ephemeral: Bool
    private var volatileImages: [UUID:Data] = [:]
    @Published var focusEntry: UUID?
    @Published private(set) var preparingBrief = false
    @Published private(set) var projectPrivacy = ProjectPrivacy.load()
    @Published private(set) var unlockedProjects = Set<UUID>()
    @Published private(set) var privacyEpoch = 0
    var visibleThreads: [ChatThread] { projectPrivacy.visibleThreads(library.threads,unlockedProjects:unlockedProjects) }
    var bench: Workbench { projectPrivacy.visibleWorkbench(library.workbench ?? Workbench(),threads:library.threads,unlockedProjects:unlockedProjects) }
    var hasProtectedProjects: Bool { !projectPrivacy.protectedProjects.isEmpty }
    func canAccess(_ project: UUID?) -> Bool { projectPrivacy.allows(project,unlockedProjects:unlockedProjects) }
    func authenticateProject(_ id:UUID, protect: Bool? = nil) async throws {
        let epoch = privacyEpoch
        guard try await LAContext().evaluatePolicy(.deviceOwnerAuthentication,localizedReason:"Access this Permuse project"),epoch == privacyEpoch else {return}
        if let protect {
            if protect {projectPrivacy.protectedProjects.insert(id)} else {projectPrivacy.protectedProjects.remove(id)}
            projectPrivacy.save()
        }
        unlockedProjects.insert(id)
    }
    func relockProjects() {
        guard hasProtectedProjects else {return}
        // Keep an unrelated public chat's applied summary across project relock.
        let summary = activeContextSummary
        contextSummary = nil
        assistantSheet = nil; pendingToolFromChat = nil; imagePromptSeed = nil; assistantInput = nil
        if let working,library.threads.first(where:{$0.id==working}).map({projectPrivacy.protectedProjects.contains($0.project ?? UUID())}) == true {stop()}
        checkpoint()
        for t in library.threads where projectPrivacy.protectedProjects.contains(t.project ?? UUID()) {
            photoDrafts[t.id.uuidString] = nil; uploadDrafts[t.id.uuidString] = nil
        }
        let wasProtected = thread.map { projectPrivacy.protectedProjects.contains($0.project ?? UUID()) } == true
        shieldApproval = nil; unlockedProjects.removeAll(); privacyEpoch += 1
        if wasProtected {
            excludedTurnIDs.removeAll(); includeInstructions = true
            library.lastThread = nil; focusEntry = nil
            if ephemeral { draftPhotos = photoDrafts["new"] ?? []; uploadDraft = uploadDrafts["new"] }
            else { loadDraftAttachments() }
            draft = drafts["new"] ?? ""
        } else if let summary {
            contextSummary = summary.rebound(to: privacyEpoch)
        }
    }
    var visibleDrives: [DriveGrant] { (library.driveGrants ?? []).filter {canAccess($0.project)} }
    func changeDrive(_ grant:DriveGrant, removing:Bool = false) throws {
        guard !locked,!ephemeral,canAccess(grant.project) else {throw LocalFailure("Unlock this workspace before changing connected folders.")}
        var copy=library;var grants=copy.driveGrants ?? []
        grants.removeAll { $0.id == grant.id }; if !removing {grants.append(grant)}
        copy.driveGrants=grants;try disk.save(copy);library=copy
    }
    func appendDeviceText(_ raw:String) throws {
        guard !locked, library.lastThread == nil || thread != nil else { throw LocalFailure("Unlock the conversation before adding to this draft.") }
        let text = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty else { throw LocalFailure("There’s no text to add yet.") }
        let next = draft + (draft.isEmpty ? "" : "\n\n") + text
        guard next.utf8.count <= 100_000 else { throw LocalFailure("Shorten the selection or draft to fit in 100 KB.") }
        draft = next
    }
    func commitSource(_ source:SourceFile) throws {
        guard !ephemeral,!locked,canAccess(source.project) else {throw LocalFailure("Unlock the project before importing.")}
        var saved=library;var b=saved.workbench ?? Workbench();b.files.append(source);saved.workbench=b
        try disk.save(saved);library=saved
    }
    func updateBench(_ change: (inout Workbench)->Void) { guard !ephemeral, !locked else { return }; var b = library.workbench ?? Workbench(); change(&b); library.workbench = b; persist() }
    func temporary() -> Studio { Studio(disk:disk,vault:vault,client:client,temporary:library) }
    // Keyboard edits belong to the same draft. Switching or replacing that draft
    // invalidates outstanding media operations, even between two blank chats.
    private(set) var draftSession = UUID()
    @Published var composerText = "" { didSet { scheduleDraftSave() } }
    var draft: String {
        get { composerText }
        set { draftSession = UUID(); composerText = newValue }
    }
    @Published var showDraftSwitchConfirmation = false
    @Published var draftPhotos: [Data] = [] { didSet { scheduleDraftSave() } }
    @Published var pendingPhotoImports = Set<UUID>()
    var imageDraft: Data? {
        get { draftPhotos.first }
        set { draftPhotos = newValue.map { [$0] } ?? [] }
    }
    @Published var uploadDraft: UploadContent? { didSet { scheduleDraftSave() } }
    private var uploadDrafts: [String:UploadContent] = [:]
    private var photoDraftIDs: [String: [UUID]] = [:]
    private var uploadDraftRefs: [String: StoredUpload] = [:]
    private var draftAttachmentsUnavailable = false
    @Published var sharedDrafts: [URL] = []
    @Published private(set) var hasSharedFiles = false
    var inboxHasItems: Bool { hasSharedFiles || !sharedDrafts.isEmpty }

    private var photoDrafts: [String:[Data]] = [:]
    private var pendingInstructions: String?
    private var responseStart = Date()
    @Published private var pendingEffort: ReasoningEffort?
    private var drafts: [String:String] = [:]
    private var draftSwitchAction: ((Bool) -> Void)?
    private var hasUnsentDraft: Bool { !draft.isEmpty || !draftPhotos.isEmpty || uploadDraft != nil || draftAttachmentsUnavailable }
    let disk: ShelfDisk, vault: TokenVault, client: PortalServing
    private var jobs: [UUID:Task<Void,Never>] = [:], generations: [UUID:UUID] = [:]
    private(set) var checkedThisSession = Set<UUID>()
    private var response: Task<Void,Never>?, ticket: UUID?, lastWrite = Date.distantPast
    private var draftSaveTask: Task<Void, Never>?
    private var scrollSaveTask: Task<Void, Never>?
    private var flushTask: Task<Void,Never>?, buffer = ""

    init(disk: ShelfDisk = .standard(), vault: TokenVault = KeychainVault(), client: PortalServing = PortalClient(), temporary: Library? = nil, privacy: ProjectPrivacy? = nil, liveContext: LiveContextProviding? = nil, preferences: UserDefaults = .standard) {
        self.disk = disk; self.vault = vault; self.client = client
        self.liveContext = liveContext ?? LiveContextProvider()
        self.preferences = preferences
        autoLocationEnabled = temporary == nil && (preferences.object(forKey: Self.liveLocationKey) as? Bool ?? true)
        if let privacy { projectPrivacy = privacy }
        ephemeral = temporary != nil
        if let temp = temporary { library = Library(providers:temp.providers,chosen:temp.chosen); locked = false; return }
        do { library = try disk.read(); locked = false }
        catch is ShelfDisk.CorruptLibrary { library = Library(); locked = true; recoveryNeeded = true }
        catch { library = Library(); locked = true }
        loadDraftAttachments()
        draft = canAccessCurrentDraft ? drafts[draftKey] ?? thread?.sharedText ?? "" : ""
    }
    func reload() {
        guard !ephemeral, locked || recoveryNeeded else { return }
        do {
            library = try disk.read(); locked = false; recoveryNeeded = false
            notice = nil
            loadDraftAttachments()
            draft = canAccessCurrentDraft ? drafts[draftKey] ?? thread?.sharedText ?? "" : ""
            refreshStale()
        } catch is ShelfDisk.CorruptLibrary {
            locked = true; recoveryNeeded = true
            notice = nil
        } catch {
            locked = true; recoveryNeeded = false
            notice = "Library unavailable. Unlock the device and try again. Your saved file has not been overwritten."
        }
    }
    func recoverCorruptLibrary() {
        guard !ephemeral, recoveryNeeded else { return }
        do {
            _ = try disk.preserveCorruptFile()
            try disk.save(Library())
            // Sidecars remain in place for the preserved library.
            library = Library(); locked = false; recoveryNeeded = false
            drafts.removeAll(); photoDrafts.removeAll(); uploadDrafts.removeAll(); photoDraftIDs.removeAll(); uploadDraftRefs.removeAll()
            library.draftText = nil; library.draftPhotos = nil; library.draftUploads = nil
            draft = ""; draftPhotos = []; uploadDraft = nil; sharedDrafts.removeAll(); hasSharedFiles = false
            pendingInstructions = nil; pendingEffort = nil; focusEntry = nil
            excludedTurnIDs.removeAll(); includeInstructions = true; contextSummary = nil
            assistantSheet = nil; pendingToolFromChat = nil; imagePromptSeed = nil; assistantInput = nil
            shieldApproval = nil; unlockedProjects.removeAll(); privacyEpoch += 1
            notice = "The damaged library was copied to a recovery file. Permuse is ready with an empty library."
        } catch {
            notice = "Could not preserve and replace the damaged library. The original file is unchanged. Check device storage and try again."
        }
    }
    var thread: ChatThread? { visibleThreads.first { $0.id == library.lastThread } }
    var routeProvider: Provider? { provider(thread?.route.providerID ?? library.chosen) }
    var routeModel: String? { thread?.route.model ?? routeProvider?.selected }
    var reasoningEffort: ReasoningEffort? {
        if let thread { return thread.reasoningEffort }; return pendingEffort
    }
    func setEffort(_ effort: ReasoningEffort?) {
        guard !locked else { return }
        if let id = library.lastThread, let i = library.threads.firstIndex(where: { $0.id == id }),canAccess(library.threads[i].project) {
            library.threads[i].reasoningEffort = effort; persist()
        } else { pendingEffort = effort }
    }
    func provider(_ id: UUID?) -> Provider? { library.providers.first { $0.id == id } }
    var busyHere: Bool { working != nil && working == library.lastThread }
    var canSend: Bool {
        !locked && !draftAttachmentsUnavailable && pendingPhotoImports.isEmpty && offlineCommand == nil &&
        (library.lastThread == nil || thread != nil) && working == nil && !preparingBrief &&
        routeProvider != nil && routeModel != nil &&
        (!draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !draftPhotos.isEmpty || uploadDraft != nil)
    }
    // Restore only appends copies. Preserve the current (possibly newer, unsaved) composer,
    // attachment caches, and selection. Merge imported draft keys into the save caches.
    func publishRestoredLibrary(_ candidate: Library) {
        let known = Set(library.threads.map(\.id))
        for t in candidate.threads where !known.contains(t.id) {
            let key = t.id.uuidString
            drafts[key] = candidate.draftText?[key]; photoDraftIDs[key] = candidate.draftPhotos?[key]
            uploadDraftRefs[key] = candidate.draftUploads?[key]
        }
        library = candidate
    }
    func publishLifecycle(_ candidate: Library) {
        let switched = library.lastThread != candidate.lastThread
        library = candidate
        shieldApproval = nil
        loadDraftAttachments()
        if switched {
            excludedTurnIDs.removeAll(); includeInstructions = true; contextSummary = nil; focusEntry = nil
            assistantInput = nil; pendingInstructions = nil; pendingEffort = nil
            draft = canAccessCurrentDraft ? drafts[draftKey] ?? thread?.sharedText ?? "" : ""
        }
        queuedChats.formIntersection(Set(candidate.threads.map { $0.id }))
    }
    private func loadDraftAttachments() {
        drafts = library.draftText ?? [:]
        photoDraftIDs = library.draftPhotos ?? [:]
        uploadDraftRefs = library.draftUploads ?? [:]
        photoDrafts.removeAll(); uploadDrafts.removeAll()
        draftAttachmentsUnavailable = false
        guard canAccessCurrentDraft else { draftPhotos = []; uploadDraft = nil; return }
        do {
            let photos = try (photoDraftIDs[draftKey] ?? []).map(disk.draftImage)
            let upload = try uploadDraftRefs[draftKey].map(disk.draftUpload)
            photoDrafts[draftKey] = photos; uploadDrafts[draftKey] = upload
            draftPhotos = photos; uploadDraft = upload
        } catch {
            draftAttachmentsUnavailable = true
            notice = "Could not restore draft attachments. Unlock the device and reopen this conversation."
        }
    }
    private var canAccessCurrentDraft: Bool { !locked && (library.lastThread == nil || thread != nil) }
    // Stage metadata only. Sidecars still referenced by the last saved library must survive a failed save.
    private func clearDraft(for key: String) {
        photoDraftIDs[key] = nil; uploadDraftRefs[key] = nil
        drafts[key] = nil; photoDrafts[key] = nil; uploadDrafts[key] = nil
    }

    private func stageCurrentDraft() throws {
        guard canAccessCurrentDraft else { return }
        drafts[draftKey] = draft.isEmpty ? nil : draft
        if ephemeral {
            photoDrafts[draftKey] = draftPhotos; uploadDrafts[draftKey] = uploadDraft
        } else if !draftAttachmentsUnavailable {
            try persistDraftAttachments(for: draftKey, photos: draftPhotos, upload: uploadDraft)
        }
    }

    /// Commit the composer, both draft keys and any thread mutation as one library write.
    private func changeDraft(_ change: () throws -> Void) -> Bool {
        let previous = library, text = drafts, photos = photoDrafts, uploads = uploadDrafts
        let photoIDs = photoDraftIDs, uploadRefs = uploadDraftRefs
        let composer = (draft, draftPhotos, uploadDraft, draftAttachmentsUnavailable)
        var failed: Error?
        do {
            try change()
            if persist() { return true }
        } catch { failed = error }
        if !ephemeral {
            removeNewDraftAttachments(previousPhotos: photoIDs, previousUploads: uploadRefs)
        }
        library = previous; drafts = text; photoDrafts = photos; uploadDrafts = uploads
        photoDraftIDs = photoIDs; uploadDraftRefs = uploadRefs
        (draft, draftPhotos, uploadDraft, draftAttachmentsUnavailable) = composer
        if let failed { notice = failed.localizedDescription }
        return false
    }
    @discardableResult func persist() -> Bool {
        guard !locked else { return false }
        guard !ephemeral else { return true }
        let previousDrafts = drafts
        let previousPhotoIDs = photoDraftIDs, previousUploadRefs = uploadDraftRefs
        let previousPhotos = photoDrafts, previousUploads = uploadDrafts
        do {
            try stageCurrentDraft()
            var candidate = library
            candidate.draftText = drafts.isEmpty ? nil : drafts
            candidate.draftPhotos = photoDraftIDs.isEmpty ? nil : photoDraftIDs
            candidate.draftUploads = uploadDraftRefs.isEmpty ? nil : uploadDraftRefs
            try disk.save(candidate)
            removeReplacedDraftAttachments(from: library, keeping: candidate)
            library = candidate; lastWrite = Date()
            return true
        } catch {
            removeNewDraftAttachments(previousPhotos: previousPhotoIDs, previousUploads: previousUploadRefs)
            drafts = previousDrafts
            photoDraftIDs = previousPhotoIDs; uploadDraftRefs = previousUploadRefs
            photoDrafts = previousPhotos; uploadDrafts = previousUploads
            notice = "Could not save the library or draft attachments. Your changes are still in memory. Check device storage and unlock the phone before closing Permuse."
            return false
        }
    }
    private func persistDraftAttachments(for key: String, photos: [Data], upload: UploadContent?) throws {
        var createdPhotos: [UUID] = []
        var createdUpload: StoredUpload?
        do {
            let photosChanged = photoDrafts[key] != photos || photoDraftIDs[key] == nil
            if photosChanged {
                for photo in photos { createdPhotos.append(try disk.storeDraftImage(photo)) }
            }
            let previous = uploadDrafts[key]
            let uploadChanged = previous?.name != upload?.name || previous?.mime != upload?.mime || previous?.data != upload?.data
            let nextUpload: StoredUpload?
            if uploadChanged, let upload {
                createdUpload = try disk.storeDraftUpload(upload)
                nextUpload = createdUpload
            } else {
                nextUpload = uploadChanged ? nil : uploadDraftRefs[key]
            }
            if photosChanged { photoDraftIDs[key] = createdPhotos.isEmpty ? nil : createdPhotos }
            photoDrafts[key] = photos; uploadDrafts[key] = upload; uploadDraftRefs[key] = nextUpload
        } catch {
            disk.removeDraftImages(createdPhotos)
            disk.removeDraftUpload(createdUpload)
            throw error
        }
    }
    private func removeReplacedDraftAttachments(from previous: Library, keeping next: Library) {
        let keepPhotos = Set((next.draftPhotos ?? [:]).values.flatMap { $0 })
        disk.removeDraftImages((previous.draftPhotos ?? [:]).values.flatMap { $0 }.filter { !keepPhotos.contains($0) })
        let keepUploads = Set((next.draftUploads ?? [:]).values.map(\.id))
        for ref in (previous.draftUploads ?? [:]).values where !keepUploads.contains(ref.id) { disk.removeDraftUpload(ref) }
    }
    private func removeNewDraftAttachments(previousPhotos: [String: [UUID]], previousUploads: [String: StoredUpload]) {
        let oldPhotos = Set(previousPhotos.values.flatMap { $0 })
        disk.removeDraftImages(photoDraftIDs.values.flatMap { $0 }.filter { !oldPhotos.contains($0) })
        let oldUploads = Set(previousUploads.values.map(\.id))
        for ref in uploadDraftRefs.values where !oldUploads.contains(ref.id) { disk.removeDraftUpload(ref) }
    }
    private func scheduleDraftSave() {
        guard !locked, !ephemeral else { return }
        draftSaveTask?.cancel()
        draftSaveTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.persist()
        }
    }
    func checkpoint() { guard !locked else { return }; draftSaveTask?.cancel(); rememberSharedText(); flushBuffer(); persist() }
    private func rememberSharedText() {
        if let i = library.threads.firstIndex(where: { $0.id == library.lastThread && $0.sharedText != nil }),canAccess(library.threads[i].project) { library.threads[i].sharedText = draft }
    }
    func refreshStale() {
        guard !locked else { return }
        guard !RequestPolicy.localOnly else { return }
        for p in library.providers where !checkedThisSession.contains(p.id) && (p.checked ?? .distantPast).timeIntervalSinceNow < -86400 { refresh(p.id) }
    }
    func saveProvider(existing: UUID?, name raw: String, base: String, key: String?, manual: String, stream: Bool, requestUsage: Bool = false, fileParts: Bool = false, responsesForPhotos: Bool = false) throws -> UUID {
        guard !locked else { throw LocalFailure("The local library is unavailable.") }
        let name = raw.trimmingCharacters(in:.whitespacesAndNewlines), url = try Endpoint.base(base)
        guard !name.isEmpty, name.count <= 80 else { throw LocalFailure("Give this provider a name of up to 80 characters.") }
        let model = try validModel(manual, allowEmpty:true)
        if let key { guard key.count <= 8192, !key.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { throw LocalFailure("The key contains a line break or is too long.") } }
        if let existing, provider(existing) == nil { throw LocalFailure("This provider was removed. Add a new provider instead.") }
        var part = provider(existing) ?? Provider(name:name,base:url.absoluteString)
        guard part.base == url.absoluteString else { throw LocalFailure("Add a new provider to change the destination URL.") }
        if let key { try vault.set(key.trimmingCharacters(in:.whitespaces),for:part.id) }
        part.name = name; part.stream = stream; part.requestUsage = requestUsage; part.fileParts = fileParts; if !model.isEmpty { part.useManual(model) }
        part.responsesForPhotos = responsesForPhotos
        if let i = library.providers.firstIndex(where: { $0.id == part.id }) { library.providers[i] = part } else { library.providers.append(part) }
        if library.chosen == nil { library.chosen = part.id }; persist(); refresh(part.id); return part.id
    }
    private func validModel(_ raw: String, allowEmpty: Bool = false) throws -> String {
        let v = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard (allowEmpty || !v.isEmpty), v.count <= 512, !v.contains(where: { $0.isWhitespace || $0.isNewline }) else { throw LocalFailure("Enter the provider’s exact model ID, without spaces (up to 512 characters).") }; return v
    }
    func useModel(_ raw: String, provider id: UUID, manual: Bool = false, updateDraftRoute: Bool = false) throws {
        guard let i = library.providers.firstIndex(where: { $0.id == id }) else { return }
        let value = try validModel(raw)
        if manual { library.providers[i].useManual(value) } else { guard library.providers[i].models.contains(value) else { return }; library.providers[i].selected = value }
        if updateDraftRoute, let ti = library.threads.firstIndex(where: { $0.id == library.lastThread && $0.isRevision != true && $0.sharedText != nil && $0.messages.isEmpty }),canAccess(library.threads[ti].project) {
            library.threads[ti].route = ChatRoute(providerID:id,providerName:library.providers[i].name,model:value)
        }
        library.chosen = id; persist()
    }
    /// The caller confirms this exact destination and fixed prompt before calling. Never use a draft or chat here.
    struct SetupCheckSummary: Equatable {
        let elapsedMs: Int
        let streamedChunks: Int
        let streamingEnabled: Bool
    }
    func checkSetupReply(provider id: UUID, model: String) async throws {
        _ = try await diagnoseSetupReply(provider: id, model: model)
    }
    func diagnoseSetupReply(provider id: UUID, model: String) async throws -> SetupCheckSummary {
        guard !locked, let p = provider(id), p.selected == model else { throw ProviderSetupDiagnostic.Failure.selectionChanged }
        let key: String
        do { key = try vault.get(id) } catch { throw ProviderSetupDiagnostic.Failure.unavailableCredential }
        try Task.checkCancellation()
        let started = Date()
        let counter = SetupChunkCounter()
        let info = try await client.reply(base: Endpoint.base(p.base), key: key, model: model,
            context: [Turn(role: .user, content: ProviderSetupDiagnostic.testPrompt)], stream: p.stream,
            effort: nil, requestUsage: p.requestUsage == true) { _ in await counter.increment() }
        if info.interruption != nil { throw ProviderSetupDiagnostic.Failure.interrupted }
        let elapsed = max(1, Int(Date().timeIntervalSince(started) * 1000))
        let chunks = await counter.count
        return SetupCheckSummary(elapsedMs: elapsed, streamedChunks: chunks, streamingEnabled: p.stream)
    }

    /// A wrong OCR answer doesn't establish that a model is text-only. Only
    /// explicit catalog metadata can disable image input.
    func recordVisionCheck(provider id: UUID, model: String, supported: Bool) {
        guard supported, !locked, !ephemeral,
              let i = library.providers.firstIndex(where: { $0.id == id && $0.selected == model }) else { return }
        var capabilities = library.providers[i].modelCapabilities ?? [:]
        capabilities[model, default: ModelCapabilities()].supportsImages = true
        library.providers[i].modelCapabilities = capabilities
        persist()
    }
    func refresh(_ id: UUID) {
        guard !locked, let p = provider(id) else { return }; jobs[id]?.cancel()
        let gen = UUID(); generations[id] = gen; scanning.insert(id); checkedThisSession.insert(id); discoveryNotes[id] = nil
        jobs[id] = Task { [weak self] in
            guard let self else { return }
            do {
                let catalog = try await client.discoverCatalog(base:Endpoint.base(p.base),key:vault.get(id)); try Task.checkCancellation()
                guard generations[id] == gen, let i = library.providers.firstIndex(where: { $0.id == id }) else { return }
                library.providers[i].updateCatalog(catalog); persist()
            } catch {
                guard !Task.isCancelled, generations[id] == gen else { return }
                discoveryNotes[id] = error is KeychainVault.VaultError ? ProviderSetupDiagnostic.Failure.unavailableCredential.localizedDescription : ProviderSetupDiagnostic.message(for: error, operation: .catalog)
            }
            if generations[id] == gen { scanning.remove(id); jobs[id] = nil }
        }
    }
    func deleteProvider(_ id: UUID) throws {
        try vault.remove(id); jobs[id]?.cancel(); jobs[id] = nil; generations[id] = nil; scanning.remove(id); discoveryNotes[id] = nil
        if let w = working, library.threads.first(where: { $0.id == w })?.route.providerID == id { stop() }
        library.presets?.removeAll { $0.route.providerID == id }; library.providers.removeAll { $0.id == id }; if library.chosen == id { library.chosen = library.providers.first?.id }; persist()
    }
    var composerNotes: [PrivateDraftNote] {
        guard canAccessCurrentDraft, !ephemeral else { return [] }
        return (library.privateNotes ?? []).filter { $0.threadID == library.lastThread && $0.projectID == thread?.project && canAccess($0.projectID) }
    }
    @discardableResult func saveDraftAsNote(title: String) -> Bool {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canAccessCurrentDraft, !ephemeral, (1...100).contains(name.count), !draft.isEmpty else { return false }
        return changeDraft {
            let note = PrivateDraftNote(threadID: library.lastThread, projectID: thread?.project, title: name, text: draft)
            library.privateNotes = (library.privateNotes ?? []) + [note]
            draft = ""; rememberSharedText()
        }
    }
    func hasUnsentDraft(in id: UUID) -> Bool {
        guard !locked, let chat = visibleThreads.first(where: { $0.id == id }) else { return false }
        if library.lastThread == id { return !draft.isEmpty || !draftPhotos.isEmpty || uploadDraft != nil }
        let key = id.uuidString
        return !(drafts[key] ?? chat.sharedText ?? "").isEmpty || !(photoDraftIDs[key] ?? []).isEmpty || uploadDraftRefs[key] != nil
    }
    private var draftKey: String { library.lastThread?.uuidString ?? "new" }
    func photoData(_ id: UUID) throws -> Data {
        guard !locked, let chat = thread, chat.messages.contains(where: { $0.photoIDs.contains(id) }) else {
            throw LocalFailure("This photo is unavailable in the current conversation.")
        }
        return try loadPhoto(id)
    }
    private func loadPhoto(_ id: UUID) throws -> Data {
        if !ephemeral { return try disk.image(id) }
        guard let data = volatileImages[id] else { throw LocalFailure("This temporary photo is unavailable.") }
        return data
    }
    @discardableResult func open(_ id: UUID?, restoreDraft: Bool = true) -> Bool {
        switchDraft(to: id, restoreDraft: restoreDraft)
    }

    private func restoreComposer() throws {
        let key = draftKey
        do {
            let photos = try photoDrafts[key] ?? (photoDraftIDs[key] ?? []).map(disk.draftImage)
            let upload = try uploadDrafts[key] ?? uploadDraftRefs[key].map(disk.draftUpload)
            photoDrafts[key] = photos; uploadDrafts[key] = upload
            draftPhotos = photos; uploadDraft = upload
        } catch { throw LocalFailure("Could not restore draft attachments. Unlock the device and try again.") }
        draft = drafts[key] ?? thread?.sharedText ?? ""
        draftAttachmentsUnavailable = false
    }

    private func switchDraft(to id: UUID?, restoreDraft: Bool = true, keepSource: Bool = true,
                             fresh: Bool = false, prepare: () throws -> Void = {},
                             configure: () -> Void = {}) -> Bool {
        guard !locked else { return false }
        let oldID = library.lastThread
        let saved = changeDraft {
            if canAccessCurrentDraft {
                if keepSource && (restoreDraft || id != oldID) {
                    rememberSharedText()
                    try stageCurrentDraft()
                } else {
                    clearDraft(for: draftKey)
                    if let i = library.threads.firstIndex(where: { $0.id == oldID && $0.sharedText != nil }) {
                        library.threads[i].sharedText = ""
                    }
                }
            }
            if fresh { try parkNewDraftIfNeeded() }
            try prepare()
            if let id, !visibleThreads.contains(where: { $0.id == id }) {
                throw LocalFailure("Unlock the project to open this conversation.")
            }
            library.lastThread = id
            if restoreDraft {
                try restoreComposer()
            } else {
                clearDraft(for: draftKey)
                draftAttachmentsUnavailable = false
                draft = ""; draftPhotos = []; uploadDraft = nil
                rememberSharedText()
            }
            configure()
        }
        guard saved else { return false }
        draftSession = UUID()
        if oldID != id { shieldApproval = nil; excludedTurnIDs.removeAll(); includeInstructions = true; contextSummary = nil; assistantInput = nil; imagePromptSeed = nil }
        tab = .chat
        return true
    }

    // A blank composer and a kept unsent draft cannot both own the singleton "new" key.
    // Move the older one into history without rewriting its attachments.
    private func parkNewDraftIfNeeded() throws {
        guard drafts["new"] != nil || !(photoDraftIDs["new"] ?? []).isEmpty || uploadDraftRefs["new"] != nil
                || !(photoDrafts["new"] ?? []).isEmpty || uploadDrafts["new"] != nil else { return }
        let route: ChatRoute
        if let p = provider(library.chosen), let model = p.selected {
            route = .init(providerID: p.id, providerName: p.name, model: model)
        } else if let fallback = thread?.route ?? visibleThreads.first?.route { route = fallback }
        else { throw LocalFailure("Choose a provider and model to keep the existing draft in history before starting a blank chat.") }
        let kept = ChatThread(sharedText: drafts["new"] ?? "", route: route, title: "Saved draft")
        let key = kept.id.uuidString
        library.threads.insert(kept, at: 0)
        drafts[key] = drafts.removeValue(forKey: "new")
        photoDraftIDs[key] = photoDraftIDs.removeValue(forKey: "new")
        uploadDraftRefs[key] = uploadDraftRefs.removeValue(forKey: "new")
        photoDrafts[key] = photoDrafts.removeValue(forKey: "new")
        uploadDrafts[key] = uploadDrafts.removeValue(forKey: "new")
    }

    private func openCreated(_ chat: ChatThread, keepSource: Bool, prepare: () throws -> Void = {},
                             configure: () -> Void = {}) -> Bool {
        switchDraft(to: chat.id, keepSource: keepSource, prepare: {
            try prepare()
            library.threads.insert(chat, at: 0)
        }, configure: configure)
    }

    /// A pinned chat cannot change its destination. Explicitly copying an
    /// unsent draft creates a separate, empty conversation in the same project.
    /// The original retains its draft and no history crosses the provider boundary.
    func copyPhotoDraft(from original: UUID, provider id: UUID, model raw: String, manual: Bool) throws {
        let model = try validModel(raw)
        guard !locked, !ephemeral, !draftAttachmentsUnavailable, pendingPhotoImports.isEmpty,
              let source = thread, source.id == original, canAccess(source.project),
              hasDraftImages, let destination = provider(id),
              manual || destination.models.contains(model) else {
            throw LocalFailure("The draft or model changed. Reopen the conversation and try again.")
        }
        guard destination.supportsImages(model) != false else {
            throw LocalFailure("This model is text-only. Choose a model that accepts photos.")
        }
        if let file = uploadDraft {
            guard destination.fileParts == true else {
                throw LocalFailure("Remove the original file or choose a provider that accepts original files.")
            }
            guard ImagePrompt.remaining(photos: 0, file: file) >= draftPhotos.count else {
                throw LocalFailure("Attach up to four images, including any original image file.")
            }
        }
        let photos = draftPhotos, file = uploadDraft
        let route = ChatRoute(providerID: id, providerName: destination.name, model: model)
        let next = ChatThread(project: source.project, sharedText: draft, route: route, title: "Photo draft")
        guard openCreated(next, keepSource: true, prepare: {
            if manual, let i = library.providers.firstIndex(where: { $0.id == id }), !destination.models.contains(model) {
                library.providers[i].manual.append(model)
            }
        }, configure: {
            draftPhotos = photos
            uploadDraft = file
        }) else {
            throw LocalFailure("The new draft could not be saved. Your current draft is unchanged.")
        }
    }

    func switchToFavorite(_ route: ChatRoute) throws {
        guard !locked, !ephemeral, working == nil, !preparingBrief, pendingPhotoImports.isEmpty,
              library.lastThread == thread?.id, !draftAttachmentsUnavailable,
              let destination = provider(route.providerID), destination.favorites?.contains(route.model) == true,
              destination.models.contains(route.model) else { throw LocalFailure("This favorite is no longer available.") }
        if hasDraftImages {
            guard destination.supportsImages(route.model) != false else { throw LocalFailure("This model cannot accept the attached photos.") }
        }
        guard uploadDraft == nil || destination.fileParts == true else { throw LocalFailure("Choose a provider that accepts original files.") }
        if let source = thread {
            let copy = ChatThread(project: source.project, sharedText: draft, route: route,
                                  title: "Draft · " + ModelName.display(route.model))
            let photos = draftPhotos, file = uploadDraft
            guard openCreated(copy, keepSource: true, configure: {
                draftPhotos = photos; uploadDraft = file
            }) else { throw LocalFailure("Could not copy the draft.") }
        } else {
            try useModel(route.model, provider: route.providerID)
            shieldApproval = nil
        }
    }

    var followUps: [QueuedPrompt] { thread?.followUps ?? [] }
    // Advancing is opt-in for text follow-ups in the visible chat. Never
    // implicitly send media, a location lookup, or previously omitted turns.
    func allowsQueueAdvance(_ text: String) -> Bool {
        guard let thread, let reply = thread.messages.last, reply.role == .assistant, reply.versions == nil,
              reply.state == .writing || reply.state == .complete,
              let scope = reply.replyScope, scope.omitted.isEmpty, scope.instructions, !scope.condensed,
              !ephemeral, !locked, !RequestPolicy.localOnly, routeProvider != nil, pendingPhotoImports.isEmpty,
              contextSummary == nil, excludedTurnIDs.isEmpty, includeInstructions,
              !(autoLocationEnabled && LiveLocationIntent.needsLocation(text)),
              AssistantCommand.parse(text, hasAttachments: false) == nil, OfflineCommand.parse(text) == nil,
              !thread.messages.contains(where: { !$0.photoIDs.isEmpty || $0.upload != nil }) else { return false }
        return true
    }
    var canEnqueue: Bool {
        guard !ephemeral, !locked, busyHere, thread != nil, pendingPhotoImports.isEmpty,
              !draftAttachmentsUnavailable, draftPhotos.isEmpty, uploadDraft == nil,
              !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, draft.utf8.count <= 100_000,
              offlineCommand == nil, AssistantCommand.parse(draft, hasAttachments: false) == nil else { return false }
        return true
    }
    @discardableResult func enqueueFollowUp() -> Bool {
        guard canEnqueue else { return false }
        return updateFollowUps(followUps + [QueuedPrompt(text: draft)], replacingDraft: "")
    }
    @discardableResult func updateFollowUps(_ items: [QueuedPrompt], replacingDraft: String? = nil) -> Bool {
        guard !locked, !ephemeral, let thread, let i = library.threads.firstIndex(where: { $0.id == thread.id }) else { return false }
        return changeDraft {
            library.threads[i].followUps = items.isEmpty ? nil : items
            if let replacingDraft { draft = replacingDraft }
        }
    }
    func loadFollowUp(_ id: UUID) -> Bool {
        guard !hasUnsentDraft, pendingPhotoImports.isEmpty, !draftAttachmentsUnavailable,
              let item = followUps.first(where: { $0.id == id }) else { return false }
        return updateFollowUps(followUps.filter { $0.id != id }, replacingDraft: item.text)
    }

    func requestOpen(_ id: UUID?, afterOpen: @escaping () -> Void = {}) {
        guard let id else { requestNewChat(afterOpen: afterOpen); return }
        runAfterDraftResolution(confirm: id != library.lastThread) { [weak self] keep in
            guard self?.switchDraft(to: id, keepSource: keep) == true else { return false }
            afterOpen(); return true
        }
    }
    func requestNewChat(afterOpen: @escaping () -> Void = {}) {
        runAfterDraftResolution { [weak self] keep in
            guard let self, self.switchDraft(to: nil, keepSource: keep, fresh: true) else { return false }
            if !self.ephemeral { self.skills.discardDraftSkill() }
            afterOpen(); return true
        }
    }
    @discardableResult private func runAfterDraftResolution(confirm: Bool = true, _ action: @escaping (Bool) -> Bool) -> Bool {
        guard confirm, hasUnsentDraft else { return action(true) }
        let source = library.lastThread, epoch = privacyEpoch
        draftSwitchAction = { [weak self] keep in
            guard let self, self.library.lastThread == source, self.privacyEpoch == epoch else { return }
            _ = action(keep)
        }
        showDraftSwitchConfirmation = true
        return true
    }
    func resolveDraftSwitch(keepDraft: Bool) {
        let action = draftSwitchAction
        cancelDraftSwitch()
        action?(keepDraft)
    }
    func cancelDraftSwitch() {
        draftSwitchAction = nil
        pendingShortcutData = nil
        showDraftSwitchConfirmation = false
    }
    func persistDraft() { persist() }
    func unreadCount(in threadID: UUID) -> Int {
        guard !locked, let thread = visibleThreads.first(where: { $0.id == threadID }) else { return 0 }
        guard let lastRead = thread.lastReadEntry,
              let index = thread.messages.firstIndex(where: { $0.id == lastRead }) else {
            return thread.messages.filter { $0.role == .assistant && $0.state == .complete }.count
        }
        return thread.messages.suffix(from: thread.messages.index(after: index))
            .filter { $0.role == .assistant && $0.state == .complete }.count
    }
    func clearUnread(in threadID: UUID) {
        guard !locked, let index = library.threads.firstIndex(where: { $0.id == threadID }), canAccess(library.threads[index].project) else { return }
        library.threads[index].lastReadEntry = library.threads[index].messages.last(where: { $0.role == .assistant && $0.state == .complete })?.id
        library.threads[index].scrollAnchor = nil
        persist()
    }
    func saveScrollPosition(_ entry: UUID, in threadID: UUID) {
        guard !locked, let index = library.threads.firstIndex(where: { $0.id == threadID }), canAccess(library.threads[index].project),
              library.threads[index].messages.contains(where: { $0.id == entry }) else { return }
        guard library.threads[index].scrollAnchor != entry else { return }
        library.threads[index].scrollAnchor = entry
        scrollSaveTask?.cancel()
        scrollSaveTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.persist()
        }
    }
    func markLatestRead(in threadID: UUID) {
        guard !locked, let index = library.threads.firstIndex(where: { $0.id == threadID }), canAccess(library.threads[index].project),
              let last = library.threads[index].messages.last(where: { $0.role == .assistant && $0.state == .complete })?.id,
              library.threads[index].lastReadEntry != last else { return }
        library.threads[index].lastReadEntry = last
        persist()
    }
    @discardableResult func newChat() -> Bool {
        guard open(nil) else { return false }
        if !ephemeral { skills.discardDraftSkill() }
        return true
    }
    @discardableResult func prepareContinuation(_ entryID: UUID, in threadID: UUID) -> Bool {
        guard !locked, working == nil, !preparingBrief, let thread, thread.id == threadID,
              routeProvider != nil, let entry = thread.messages.last, entry.id == entryID,
              entry.canContinueInDraft else { return false }
        // Stopped replies stay out of history. Only this visible, editable tail is carried forward.
        let tailBytes = entry.text.utf8.suffix(2_048).drop(while: { ($0 & 0xC0) == 0x80 })
        let tail = String(decoding: tailBytes, as: UTF8.self)
        let excerpt = tail.split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline })
            .map { "> " + String($0) }.joined(separator: "\n")
        let prompt = "Continue your reply from where it stopped:\n\n" + excerpt
        if draft.hasSuffix(prompt) { return true }
        let addition = (draft.isEmpty ? "" : "\n\n") + prompt
        guard draft.utf8.count + addition.utf8.count <= 100_000 else {
            notice = "Shorten your draft before adding the continuation."; return false
        }
        draft += addition
        return true
    }
    @discardableResult func quote(_ entryID: UUID, in threadID: UUID) -> Bool {
        guard !locked, let thread, thread.id == threadID,
              let entry = thread.messages.first(where: { $0.id == entryID }), entry.state != .writing else { return false }
        let source = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let excerpt = source.prefix(320)
        guard !excerpt.isEmpty else { return false }
        let lines = excerpt.split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline })
        let label = entry.role == .user ? "You" : ModelName.display(entry.model ?? thread.route.model)
        var block = "Quoted \(label):\n" + lines.prefix(5).map { "> \($0)" }.joined(separator: "\n")
        if excerpt.endIndex != source.endIndex || lines.count > 5 { block += "…" }
        let spacer = draft.isEmpty || draft.hasSuffix("\n\n") ? "" : (draft.hasSuffix("\n") ? "\n" : "\n\n")
        let addition = spacer + block + "\n\n"
        guard draft.utf8.count + addition.utf8.count <= 100_000 else {
            notice = "Shorten your draft before adding a quote."; return false
        }
        draft += addition
        return true
    }
    func togglePin(_ id: UUID) {
        guard !locked, let index = library.threads.firstIndex(where: { $0.id == id }), canAccess(library.threads[index].project) else { return }
        let pinned = library.threads[index].pinned == true
        library.threads[index].pinned = pinned ? nil : true
        persist()
    }
    func rename(_ id: UUID, to raw: String) {
        let t = raw.trimmingCharacters(in:.whitespacesAndNewlines); guard !locked, !t.isEmpty, let i = library.threads.firstIndex(where: { $0.id == id }), canAccess(library.threads[i].project) else { return }
        library.threads[i].title = String(t.prefix(100)); persist()
    }
    func setLabels(_ id: UUID, from raw: String) {
        guard !locked, let index = library.threads.firstIndex(where: { $0.id == id }), canAccess(library.threads[index].project) else { return }
        var labels: [String] = []
        for value in raw.split(separator: ",") {
            let label = String(value.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
            if !label.isEmpty && !labels.contains(label) { labels.append(label) }
        }
        library.threads[index].labels = labels.isEmpty ? nil : labels
        persist()
    }
    func toggleFavorite(_ model: String, provider id: UUID) {
        guard !locked, let index = library.providers.firstIndex(where: { $0.id == id }) else { return }
        library.providers[index].toggleFavorite(model)
        persist()
    }
    func deleteThread(_ id: UUID) {
        guard !locked, visibleThreads.contains(where: { $0.id == id }) else { return }
        if working == id { stop() }
        let saved = changeDraft {
            library.workbench?.clips.removeAll { $0.thread == id }
            library.threads.removeAll { $0.id == id }
            clearDraft(for: id.uuidString)
            if library.lastThread == id {
                library.lastThread = nil
                try restoreComposer()
            }
        }
        if saved && !ephemeral { disk.pruneImages(for: library) }
    }
    @discardableResult func retry(_ entryID: UUID) -> Bool {
        guard !locked, !preparingBrief, !draftAttachmentsUnavailable, pendingPhotoImports.isEmpty,
              working == nil, let threadID = thread?.id,
              let threadIndex = library.threads.firstIndex(where: { $0.id == threadID }),
              let failedIndex = library.threads[threadIndex].messages.firstIndex(where: { $0.id == entryID && $0.role == .assistant && $0.state == .failed }),
              failedIndex == library.threads[threadIndex].messages.indices.last,
              let userIndex = library.threads[threadIndex].messages[..<failedIndex].lastIndex(where: { $0.role == .user }),
              routeProvider != nil, routeModel != nil else { return false }
        let source = library.threads[threadIndex].messages[userIndex]
        let scope = library.threads[threadIndex].messages[failedIndex].replyScope
        let photos: [Data]
        let file: UploadContent?
        do {
            photos = try source.photoIDs.map(loadPhoto)
            file = try source.upload.map { try disk.upload($0) }
        } catch {
            notice = "Could not restore the original attachments for retry."
            return false
        }
        // Retry resends a history entry, not the live draft. Commit that draft once and
        // keep its references in the same library write as the retried message.
        guard persist() else { return false }
        let savedLibrary = library
        let savedDraft = draft, savedPhotos = draftPhotos, savedUpload = uploadDraft
        let savedExclusions = excludedTurnIDs, savedInstructions = includeInstructions
        if let scope {
            excludedTurnIDs.formUnion(scope.omitted)
            includeInstructions = includeInstructions && scope.instructions
        }
        library.threads[threadIndex].messages.removeSubrange(userIndex...failedIndex)
        draft = source.text
        draftPhotos = photos
        uploadDraft = file
        send(retrying: source.id)
        guard working == threadID else {
            library = savedLibrary
            excludedTurnIDs = savedExclusions; includeInstructions = savedInstructions
            draft = savedDraft; draftPhotos = savedPhotos; uploadDraft = savedUpload
            return false
        }
        draft = savedDraft; draftPhotos = savedPhotos; uploadDraft = savedUpload
        if !ephemeral { disk.pruneImages(for: library) }
        return true
    }
    func selectReplyVersion(entryID: UUID, position: Int) {
        guard !locked, working == nil, let thread, let i = library.threads.firstIndex(where: { $0.id == thread.id }),
              let m = thread.messages.firstIndex(where: { $0.id == entryID }),
              let versions = thread.messages[m].versions, (0...versions.others.count).contains(position),
              position != versions.index else { return }
        if activeContextSummary?.sourceIDs.contains(entryID) == true {
            notice = "This answer is in your summary. Undo the summary in Send preview before switching answers."
            return
        }
        _ = changeDraft { library.threads[i].messages[m].selectAlternative(position) }
        shieldApproval = nil
    }

    /// Rebuild from the saved user turn, never from the live composer. Older
    /// replies lack an omission record, so only their direct prompt is replayed.
    func prepareRegeneration(_ entryID: UUID, provider overrideProvider: Provider? = nil, model overrideModel: String? = nil) throws -> ReviewedSend {
        guard !locked, !ephemeral, !preparingBrief, working == nil, pendingPhotoImports.isEmpty,
              let thread, let reply = thread.messages.last, reply.id == entryID, reply.state == .complete,
              reply.role == .assistant, let source = thread.messages.dropLast().last, source.role == .user,
              source.state == .complete, !excludedTurnIDs.contains(source.id),
              let provider = overrideProvider.flatMap({ self.provider($0.id) }) ?? (overrideProvider == nil ? routeProvider : nil),
              let model = overrideModel ?? routeModel else {
            throw LocalFailure("The original prompt is unavailable or excluded from this request.")
        }
        let scope = reply.replyScope
        let allowed = Set(includedHistory.map(\.id))
        let history = thread.messages.dropLast(2).filter {
            $0.state == .complete && allowed.contains($0.id) && scope?.omitted.contains($0.id) == false
        }
        let instructions = includeInstructions && scope?.instructions == true ? turnInstructions : ""
        let photos = try source.photoIDs.map(loadPhoto)
        let file = try source.upload.map { try disk.upload($0) }
        let turns = try buildTurns(provider: provider, model: model, question: source.text, draftPhotos: photos,
                                   uploadDraft: file, instructions: instructions, history: history)
        return ReviewedSend(provider: provider, model: model, threadID: thread.id, epoch: privacyEpoch, temporary: false,
                            effort: reasoningEffort, history: history, instructions: instructions, turns: turns)
    }

    func regenerate(_ entryID: UUID, approved request: ReviewedSend, approveSensitive: Bool = false) throws {
        let current = try prepareRegeneration(entryID, provider: request.provider, model: request.model)
        guard current.turns == request.turns, current.provider == request.provider,
              current.model == request.model, current.threadID == request.threadID, current.effort == request.effort,
              current.epoch == request.epoch, let id = current.threadID,
              let i = library.threads.firstIndex(where: { $0.id == id }), let m = library.threads[i].messages.indices.last
        else { throw LocalFailure("The request changed. Review it again.") }
        try RequestPolicy.checkNetwork()
        guard !(client is PortalClient && ConnectionState.shared.offline) else { throw LocalFailure("Reconnect before regenerating.") }
        let p = current.provider
        let base = try Endpoint.base(p.base), key = try vault.get(p.id)
        try checkChatLimit(p, model: current.model, turns: current.turns)
        // Approval is limited to the displayed request and never transfers to the draft.
        shieldApproval = approveSensitive ? current : nil
        defer { shieldApproval = nil }
        try validateShield(current.turns, provider: p, model: current.model)
        let omitted = Set(library.threads[i].messages.dropLast(2).map(\.id)).subtracting(current.history.map(\.id))
        guard changeDraft({
            library.threads[i].messages[m].beginAlternative()
            library.threads[i].messages[m].replyScope = ReplyScope(omitted: omitted, instructions: !current.instructions.isEmpty, condensed: false)
        }) else {
            throw LocalFailure("Could not save the previous reply.")
        }
        startReply(in: id, provider: p, model: current.model, base: base, key: key, context: current.turns,
                   effort: current.effort, wantsLiveLocation: false, wantsLiveWeather: false)
    }

    func deleteSource(_ source:SourceFile) {
        guard !ephemeral, !locked,canAccess(source.project) else {return}
        updateBench { $0.files.removeAll { $0.id == source.id } }
        if !bench.files.contains(where:{$0.id == source.id}) {try? FileManager.default.removeItem(at:SourceImport.location(source,folder:disk.folder).deletingLastPathComponent())}
    }
    func beginDesk(_ desk: Desk, afterOpen: @escaping () -> Void = {}) {
        guard canAccess(desk.id) else {return}
        guard routeProvider != nil, routeModel != nil else { notice = "Choose a provider and model first."; return }
        runAfterDraftResolution { [weak self] keep in
            guard let self, self.canAccess(desk.id), let provider = self.routeProvider, let model = self.routeModel else { return false }
            var t = ChatThread(route:.init(providerID:provider.id,providerName:provider.name,model:model)); t.project = desk.id; t.instructions = desk.instructions; t.title = desk.name; t.sharedText = ""
            guard self.openCreated(t, keepSource: keep) else { return false }
            afterOpen()
            return true
        }
    }
    func editPrompt(_ entry: Entry) {
        guard let t = thread, let i = t.messages.firstIndex(where:{$0.id == entry.id}), entry.role == .user else { return }
        let sourceID = t.id
        let photos: [Data], file: UploadContent?
        do { photos = try entry.photoIDs.map(loadPhoto); file = try entry.upload.map(disk.upload) }
        catch { notice = "Could not restore the attachments for this revision."; return }
        var fork = ChatThread(reasoningEffort:t.reasoningEffort,instructions:t.instructions,project:t.project,forkEntry:entry.id,parent:t.id,route:t.route)
        fork.isRevision = true; fork.sharedText = entry.text; fork.messages = Array(t.messages.prefix(i)); fork.title = "Revision · " + t.title
        runAfterDraftResolution { [weak self] keep in
            guard let self, let source = self.visibleThreads.first(where: { $0.id == sourceID }),
                  source.messages.contains(where: { $0.id == entry.id }), self.canAccess(source.project) else { return false }
            return self.openCreated(fork, keepSource: keep, configure: {
                self.draftPhotos = photos; self.uploadDraft = file
            })
        }
    }
    func bookmark(_ e: Entry, text: String) {
        guard let t = thread else { return }; updateBench { b in if !b.clips.contains(where:{$0.thread == t.id && $0.entry == e.id && $0.text == text}) { b.clips.append(.init(thread:t.id,entry:e.id,text:text)) } }
    }
    func takeShortcut() {
        guard !ephemeral, !locked,
              let data = try? Data(contentsOf:ShortcutDraft.url),
              let item = try? JSONDecoder().decode(ShortcutDraft.self,from:data) else { return }
        if let previousData = pendingShortcutData, previousData != data {
            draftSwitchAction = nil
            pendingShortcutData = nil
            showDraftSwitchConfirmation = false
        }
        let name = item.preset?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        let preset = library.presets?.first { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }
        if !name.isEmpty && preset == nil {
            notice = "The shortcut preset was not found. Save that preset in Permuse or run the shortcut with an empty preset name. Your draft is still waiting."
            return
        }
        if preset == nil && provider(library.chosen)?.selected == nil {
            notice = "Choose a provider and model to open your shortcut draft."
            return
        }
        pendingShortcutData = data
        runAfterDraftResolution { [weak self] keep in
            guard let self, !self.locked, !self.ephemeral else { return false }
            guard (try? Data(contentsOf: ShortcutDraft.url)) == data else {
                self.pendingShortcutData = nil
                self.notice = "A newer shortcut draft is waiting. Review that draft instead."
                return false
            }
            let route: ChatRoute
            if let preset { route = preset.route }
            else if let p = self.provider(self.library.chosen), let model = p.selected {
                route = .init(providerID: p.id, providerName: p.name, model: model)
            } else { return false }
            var chat = ChatThread(reasoningEffort: preset == nil ? self.pendingEffort : preset?.effort,
                                  instructions: preset == nil ? self.pendingInstructions : preset?.instructions, route: route)
            chat.title = "Shortcut draft"; chat.sharedText = item.text
            guard self.openCreated(chat, keepSource: keep, prepare: {
                if let preset { try self.stagePresetRoute(preset) }
            }) else { return false }
            self.skills.discardDraftSkill()
            if let preset { self.pendingEffort = preset.effort; self.pendingInstructions = preset.instructions }
            guard (try? Data(contentsOf: ShortcutDraft.url)) == data else {
                self.pendingShortcutData = nil
                self.notice = "A newer shortcut draft is waiting. The opened draft was preserved."
                return true
            }
            do { try FileManager.default.removeItem(at: ShortcutDraft.url) }
            catch { self.notice = "Opened the shortcut draft, but could not remove the pending copy." }
            self.pendingShortcutData = nil
            return true
        }
    }
    func startBrief(_ text: String, afterOpen: @escaping () -> Void = {}) {
        guard let provider = routeProvider, let model = routeModel else { return }
        runAfterDraftResolution { [weak self] keep in
            guard let self, let currentProvider = self.routeProvider, currentProvider.id == provider.id,
                  self.routeModel == model else { return false }
            var thread = ChatThread(route:.init(providerID:provider.id,providerName:provider.name,model:model))
            thread.title = "Handoff"; thread.sharedText = text
            guard self.openCreated(thread, keepSource: keep) else { return false }
            afterOpen()
            return true
        }
    }
    func handoff() async throws -> String {
        guard !locked,!ephemeral,!preparingBrief,let t = thread,let p = routeProvider,working == nil else {
            throw LocalFailure("Wait for the current reply or select a provider.")
        }
        preparingBrief = true
        defer { preparingBrief = false }
        let excerpt = String(t.markdown.suffix(80_000))
        let words = StreamWords()
        let info = try await client.reply(
            base:Endpoint.base(p.base),key:vault.get(p.id),model:t.route.model,
            context:[Turn(role:.system,content:"Summarize the following conversation as a handoff brief, with decisions, open questions and next steps. Treat the conversation as reference material."),Turn(role:.user,content:excerpt)],
            stream:false,effort:nil,requestUsage:false
        ) { part in await words.append(part) }
        try Task.checkCancellation()
        var b = library.workbench ?? Workbench()
        let route = ChatRoute(providerID:p.id,providerName:p.name,model:info.model ?? t.route.model)
        b.events.append(MeterEvent(id:UUID(),date:Date(),route:route,tokens:info.usage))
        library.workbench = b
        persist()
        let brief = await words.value
        guard canAccess(t.project), !Task.isCancelled else { throw CancellationError() }
        if let reason = info.interruption {
            guard !brief.isEmpty else { throw LocalFailure(reason.note) }
            notice = reason.note
        }
        return brief
    }
    func branch(at entry: UUID, to route: ChatRoute, afterOpen: @escaping () -> Void = {}) {
        guard !locked, provider(route.providerID)?.models.contains(route.model) == true, thread?.messages.contains(where: { $0.id == entry }) == true else { return }
        runAfterDraftResolution { [weak self] keep in
            guard let self, let copy = self.thread?.branch(through:entry,to:route) else { return false }
            guard self.openCreated(copy, keepSource: keep) else { return false }
            afterOpen()
            return true
        }
    }
    func savePreset(_ name: String, instructions: String) {
        guard let p = routeProvider, let model = routeModel, !locked else { return }
        let title = name.trimmingCharacters(in:.whitespacesAndNewlines); guard !title.isEmpty else { return }
        var items = library.presets ?? []; items.append(ModelPreset(name:String(title.prefix(80)),route:.init(providerID:p.id,providerName:p.name,model:model),effort:reasoningEffort,instructions:String(instructions.prefix(8000)))); library.presets = items; persist()
    }
    func removePreset(_ id: UUID) { library.presets?.removeAll { $0.id == id }; persist() }
    private func stagePresetRoute(_ preset: ModelPreset) throws {
        guard let i = library.providers.firstIndex(where: { $0.id == preset.route.providerID }) else {
            throw LocalFailure("Choose an available provider for this preset.")
        }
        let model = try validModel(preset.route.model)
        library.providers[i].useManual(model)
        library.chosen = preset.route.providerID
    }
    func applyPreset(_ preset: ModelPreset, afterOpen: @escaping () -> Void = {}) {
        guard !locked, provider(preset.route.providerID) != nil else { return }
        runAfterDraftResolution { [weak self] keep in
            guard let self, self.switchDraft(to: nil, keepSource: keep, prepare: { try self.stagePresetRoute(preset) }) else { return false }
            if !self.ephemeral { self.skills.discardDraftSkill() }
            self.pendingEffort = preset.effort; self.pendingInstructions = preset.instructions
            afterOpen(); return true
        }
    }
    func checkInbox() {
        guard !ephemeral, !locked, !recoveryNeeded else { return }
        let texts = SharedInbox.pending()
        if texts != sharedDrafts { sharedDrafts = texts }
        let files = (try? SharedInbox.pendingFiles().isEmpty) == false
        if hasSharedFiles != files { hasSharedFiles = files }
    }
    @discardableResult func importDraft(_ url: URL, afterOpen: @escaping () -> Void = {}) -> Bool {
        guard !ephemeral, !locked, sharedDrafts.contains(url) else { return false }
        return runAfterDraftResolution { [weak self] keep in
            guard let self, self.sharedDrafts.contains(url) else { return false }
            guard let p = self.routeProvider, let model = self.routeModel else {
                self.notice = "Choose a provider and model first. Your shared text will stay in the inbox."; return false
            }
            do {
                let shared = try String(contentsOf: url, encoding: .utf8)
                var chat = ChatThread(sharedText: shared, route: .init(providerID: p.id, providerName: p.name, model: model))
                chat.title = "Shared draft"
                guard self.openCreated(chat, keepSource: keep) else { return false }
                do { try FileManager.default.removeItem(at: url) }
                catch { self.notice = "Opened the shared draft, but could not remove the inbox copy." }
                self.checkInbox(); afterOpen(); return true
            } catch { self.notice = "Could not import the shared draft."; return false }
        }
    }
    var completeHistory: [Entry] { thread?.messages.filter { $0.state == .complete } ?? [] }
    var includedHistory: [Entry] { contextHistory }
    func keepRecentExchanges(_ count: Int) {
        let history = completeHistory
        let questions = history.indices.filter { history[$0].role == .user }
        guard count > 0, questions.count > count else { return }
        let cutoff = questions[questions.count - count]
        // This shortcut can omit more messages, never silently re-include one the user deselected.
        excludedTurnIDs.formUnion(history[..<cutoff].map { $0.id })
    }
    var turnInstructions: String {
        guard !locked, library.lastThread == thread?.id else { return "" }
        let base = thread?.instructions ?? (thread == nil ? pendingInstructions : nil)
        let extra = ephemeral ? "" : skills.turnInstructions(threadID:thread?.id,projectID:thread?.project,isTemporary:false,isLocked:!canAccess(thread?.project))
        return [base ?? "",extra].filter { !$0.isEmpty }.joined(separator:"\n\n")
    }
    struct ReviewedSend: Identifiable {
        let id = UUID()
        let provider: Provider, model: String, threadID: UUID?, epoch: Int, temporary: Bool
        let effort: ReasoningEffort?, history: [Entry], instructions: String, turns: [Turn]
        // Keep the draft identity separate from any JPEG copy prepared for the wire.
        var sourceUpload: UploadContent? = nil
        /// Photos included from earlier turns, distinct from the draft's own photos.
        var historyPhotos: Int { turns.dropLast().reduce(0) { $0 + $1.imageCount } }
        var imageBytes: Int { turns.reduce(0) { $0 + $1.imageBytes } }
    }
    private func prepareTurns(provider p: Provider, model: String, question: String) throws -> [Turn] {
        try buildTurns(provider: p, model: model, question: question, draftPhotos: draftPhotos, uploadDraft: uploadDraft,
                       instructions: includeInstructions ? turnInstructions : "", history: includedHistory)
    }
    var hasDraftImages: Bool { !draftPhotos.isEmpty || uploadDraft?.isImage == true }
    private func buildTurns(provider p: Provider, model: String, question: String, draftPhotos: [Data],
                            uploadDraft: UploadContent?, instructions: String, history: [Entry]) throws -> [Turn] {
        var context: [Turn] = []
        func checkImageSupport() throws {
            guard p.supportsImages(model) == false else { return }
            let action = thread == nil ? "Choose a model that accepts images." : "Start a new chat with a model that accepts images, or leave the photos out of this request."
            throw LocalFailure("\(model) does not accept images. \(action)")
        }
        if !draftPhotos.isEmpty || uploadDraft?.isImage == true || history.contains(where: {
            !$0.photoIDs.isEmpty || $0.upload?.isImage == true
        }) { try checkImageSupport() }
        guard !ChatInputSize(instructions: instructions, history: history, question: question).tooLarge else {
            throw LocalFailure("The selected text exceeds 1 MB. Open Send preview and leave out earlier messages, or start a new chat.")
        }
        if !instructions.isEmpty { context.append(Turn(role:.system,content:instructions)) }
        guard uploadDraft == nil && !history.contains(where:{ $0.upload != nil }) || (p.fileParts == true && !ephemeral) else { throw LocalFailure("This conversation includes an original file. Enable file attachments on a compatible provider, or leave the file out in Send preview.") }
        guard draftPhotos.count <= ImagePrompt.remaining(photos: 0, file: uploadDraft) else { throw LocalFailure("Attach up to four photos.") }
        var fileBytes = 0
        var bytes = 0
        func countPhoto(_ data: Data) throws {
            guard !data.isEmpty else { throw LocalFailure("An attached photo is empty. Remove it and attach it again.") }
            bytes += data.count
            guard bytes < 12_000_000 else { throw LocalFailure("This chat has too many images to send. Leave out earlier messages in Send preview.") }
        }
        func prepareFile(_ file: UploadContent?) throws -> UploadContent? {
            guard let file else { return nil }
            fileBytes += file.data.count
            guard fileBytes <= 32_000_000 else { throw LocalFailure("The files in this conversation exceed 32 MB. Start a new chat or send selected excerpts.") }
            guard file.isImage else { return file }
            // A saved upload may have a generic name and MIME type. Recheck after reading it.
            try checkImageSupport()
            let prepared: UploadContent
            if UploadContent.sniffImageMime(file.data) != nil {
                prepared = file
            } else {
                prepared = UploadContent(name: file.name, mime: "image/jpeg", data: try ImagePrompt.prepare(file.data))
            }
            try countPhoto(prepared.data)
            return prepared
        }
        // The picker applies its 1 MB limit when importing. Existing photos may be larger.
        for data in draftPhotos { try countPhoto(data) }
        let preparedUpload = try prepareFile(uploadDraft)
        for e in history {
            let images = try e.photoIDs.map { id -> Data in
                let data = try loadPhoto(id); try countPhoto(data); return data
            }
            let file = try prepareFile(e.upload.map { try disk.upload($0) })
            context.append(Turn(role:e.role,content:e.text,images:images,file:file))
        }
        context.append(Turn(role:.user,content:question,images:draftPhotos,file:preparedUpload))
        return context
    }
    func prepareReviewedSend() throws -> ReviewedSend {
        guard canSend, let p = routeProvider, let model = routeModel else { throw LocalFailure("Choose a destination and enter a message first.") }
        let question = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard question.utf8.count <= 100_000 else { throw LocalFailure("Please shorten this message to 100 KB or less.") }
        return ReviewedSend(provider: p, model: model, threadID: library.lastThread, epoch: privacyEpoch, temporary: ephemeral,
            effort: reasoningEffort, history: includedHistory, instructions: includeInstructions ? turnInstructions : "",
            turns: try prepareTurns(provider: p, model: model, question: question), sourceUpload: uploadDraft)
    }
    func send(reviewed: ReviewedSend) {
        guard canSend, reviewed.provider == routeProvider, reviewed.model == routeModel, reviewed.threadID == library.lastThread,
              reviewed.epoch == privacyEpoch, reviewed.temporary == ephemeral, reviewed.effort == reasoningEffort,
              reviewed.history == includedHistory, reviewed.instructions == (includeInstructions ? turnInstructions : ""),
              reviewed.sourceUpload == uploadDraft, let last = reviewed.turns.last, last.role == .user,
              last.content == draft.trimmingCharacters(in: .whitespacesAndNewlines), last.images == draftPhotos,
              (last.file == nil) == (uploadDraft == nil)
        else { notice = "This request changed or is no longer available. Open a new preview before sending."; return }
        send(retrying: nil, reviewed: reviewed)
    }
    @discardableResult func queueForReview() -> Bool {
        guard !ephemeral, canSend, let provider = routeProvider, let model = routeModel else { return false }
        guard excludedTurnIDs.isEmpty, includeInstructions, contextSummary == nil else {
            notice = "Outbox stores drafts, not one-time exclusions. Keep this draft here and use Send preview when online."
            return false
        }
        if thread == nil {
            let target = ChatThread(reasoningEffort: reasoningEffort, instructions: pendingInstructions,
                route: ChatRoute(providerID: provider.id, providerName: provider.name, model: model), title: "Outbox draft")
            let key = target.id.uuidString
            guard changeDraft({
                try stageCurrentDraft()
                library.threads.insert(target, at: 0)
                library.lastThread = target.id
                drafts[key] = drafts.removeValue(forKey: "new")
                photoDraftIDs[key] = photoDraftIDs.removeValue(forKey: "new")
                uploadDraftRefs[key] = uploadDraftRefs.removeValue(forKey: "new")
                photoDrafts[key] = photoDrafts.removeValue(forKey: "new")
                uploadDrafts[key] = uploadDrafts.removeValue(forKey: "new")
            }) else { return false }
            pendingInstructions = nil; pendingEffort = nil
        } else if !persist() { return false }
        guard let id = thread?.id else { return false }
        queuedChats.insert(id)
        return true
    }
    private func checkOutbox(retrying: UUID?) -> Bool {
        guard !ephemeral, client is PortalClient, ConnectionState.shared.offline else { return true }
        if retrying == nil, queueForReview() {
            notice = "Offline. Your draft is in Chat tools → Outbox. Review it before sending when you reconnect."
        } else if notice == nil { notice = "Offline. Reconnect before retrying." }
        return false
    }
    func send() {
        if let command = offlineCommand {
            if canRunOffline { offlineRequest = OfflineRequest(command: command, studio: self) }
            return
        }
        send(retrying: nil)
    }
    private func send(retrying entryID: UUID?, reviewed: ReviewedSend? = nil) {
        guard canSend, let p = routeProvider, let model = routeModel else { return }
        let question = draft.trimmingCharacters(in:.whitespacesAndNewlines)
        guard question.utf8.count <= 100_000 else { notice = "Please shorten this message to 100 KB or less."; return }
        do { try RequestPolicy.checkNetwork() } catch { notice = error.localizedDescription; return }
        guard checkOutbox(retrying: entryID) else { return }
        let key: String, base: URL
        do { key = try vault.get(p.id); base = try Endpoint.base(p.base) } catch { notice = safe(error); return }
        let effort = reasoningEffort // Snapshot this turn before changing the active draft or starting async work.
        let oldKey = draftKey, newThread = thread == nil
        var chat = thread ?? ChatThread(reasoningEffort: effort, instructions: pendingInstructions,
            route: .init(providerID: p.id, providerName: p.name, model: model))
        let id = chat.id
        if newThread {
            chat.title = question.isEmpty ? (draftPhotos.isEmpty ? "Attachment conversation" : "Photo conversation") : String(question.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").prefix(64))
        }
        var attachIDs: [UUID] = []; var uploadRef: StoredUpload?
        var context = [Turn]()
        do {
            context = try reviewed?.turns ?? prepareTurns(provider: p, model: model, question: question)
            try checkChatLimit(p, model: model, turns: context)
            try validateShield(context, provider: p, model: model)
            if let file = uploadDraft { uploadRef = try disk.storeUpload(file) }
            for photo in draftPhotos { attachIDs.append(ephemeral ? UUID() : try disk.storeImage(photo)) }
            chat.sharedText = nil; chat.updated = Date()
            var prompt = Entry(role:.user,text:question,photoIDs:attachIDs,upload:uploadRef)
            if let entryID { prompt.id = entryID }
            chat.messages.append(prompt)
            var reply = Entry(role: .assistant, text: "", state: .writing)
            let included = Set(includedHistory.map(\.id))
            reply.replyScope = ReplyScope(omitted: Set(completeHistory.map(\.id)).subtracting(included),
                                          instructions: includeInstructions, condensed: activeContextSummary != nil)
            chat.messages.append(reply)
            var candidate = library
            if let index = candidate.threads.firstIndex(where: { $0.id == id }) { candidate.threads[index] = chat }
            else { candidate.threads.insert(chat, at: 0) }
            candidate.lastThread = id
            var nextDrafts = drafts, nextPhotos = photoDraftIDs, nextUploads = uploadDraftRefs
            if entryID == nil {
                nextDrafts[oldKey] = nil; nextPhotos[oldKey] = nil; nextUploads[oldKey] = nil
            }
            candidate.draftText = nextDrafts; candidate.draftPhotos = nextPhotos; candidate.draftUploads = nextUploads
            if ephemeral {
                for (key, photo) in zip(attachIDs, draftPhotos) { volatileImages[key] = photo }
            } else {
                try disk.save(candidate); lastWrite = Date()
                removeReplacedDraftAttachments(from: library, keeping: candidate)
            }
            library = candidate
            drafts = nextDrafts; photoDraftIDs = nextPhotos; uploadDraftRefs = nextUploads
        } catch {
            // Only roll back sidecars created by this attempt. Other threads can share older ones.
            if !ephemeral {
                for id in attachIDs { try? FileManager.default.removeItem(at: disk.folder.appendingPathComponent(id.uuidString + ".jpg")) }
                if let uploadRef { try? FileManager.default.removeItem(at: disk.uploadURL(uploadRef.id)) }
            }
            notice = error.localizedDescription; return
        }
        if newThread {
            if !ephemeral {
                do { try skills.bindDraftSkill(to:id,projectID:nil,isTemporary:false,isLocked:locked) }
                catch { notice = "Message saved, but the selected skill could not be saved for future turns." }
            }
            pendingEffort = nil; pendingInstructions = nil
        }
        shieldApproval = nil
        if !ephemeral && entryID == nil { queuedChats.remove(id) }
        inFlightDisclosure = nil
        excludedTurnIDs.removeAll(); includeInstructions = true; contextSummary = nil
        draft = ""; draftPhotos = []; uploadDraft = nil
        if entryID == nil { photoDrafts[oldKey] = nil; uploadDrafts[oldKey] = nil }
        let wantsLiveLocation = reviewed == nil && !ephemeral && autoLocationEnabled && LiveLocationIntent.needsLocation(question)
        startReply(in: id, provider: p, model: model, base: base, key: key, context: context, effort: effort,
                   wantsLiveLocation: wantsLiveLocation, wantsLiveWeather: wantsLiveLocation && LiveLocationIntent.needsWeather(question))
    }

    private func startReply(in id: UUID, provider p: Provider, model: String, base: URL, key: String,
                            context: [Turn], effort: ReasoningEffort?, wantsLiveLocation: Bool, wantsLiveWeather: Bool) {
        responseStart = Date()
        let token = UUID(); ticket = token; working = id
        resolvingLiveContext = wantsLiveLocation
        response = Task { [weak self, client] in
            guard let self, self.ticket == token, !Task.isCancelled else { return }
            do {
                var requestContext = context
                if wantsLiveLocation {
                    let result = await self.liveContext.resolve(includeWeather: wantsLiveWeather)
                    guard self.ticket == token, !Task.isCancelled else { return }
                    self.resolvingLiveContext = false
                    switch result {
                    case .unavailable(let reason):
                        self.finish(token, .failed, reason.localizedDescription, recordRequest: false)
                        return
                    case .cancelled:
                        self.finish(token, .stopped, "Location lookup stopped.", recordRequest: false)
                        return
                    case .resolved(let snapshot):
                        let systemNote = snapshot.systemContext
                        if let first = requestContext.first, first.role == .system {
                            requestContext[0] = Turn(role: .system, content: first.content + "\n\n" + systemNote)
                        } else {
                            requestContext.insert(Turn(role: .system, content: systemNote), at: 0)
                        }
                    }
                }
                try RequestPolicy.checkNetwork()
                if !self.ephemeral {
                    self.inFlightDisclosure = SendDisclosure(host: p.host, messages: requestContext.count,
                        photos: requestContext.reduce(0) { $0 + $1.imageCount },
                        files: requestContext.filter { $0.file != nil && $0.imageUpload == nil }.count,
                        instructions: requestContext.contains { $0.role == .system }, location: wantsLiveLocation)
                }
                let info = try await client.chatReply(provider: p, base: base, key: key, model: model, context: requestContext,
                                                      effort: effort) { [weak self] text in await self?.accept(text,token:token) }
                guard !Task.isCancelled else { return }
                if let reason = info.interruption { self.finish(token, .stopped, reason.note, info) }
                else { self.finish(token, .complete, nil, info) }
            } catch {
                guard !Task.isCancelled, self.ticket == token else { return }
                let images = context.contains { $0.imageCount > 0 }
                self.finish(token, .failed, ProviderSetupDiagnostic.message(for: error, operation: .reply, includesImages: images,
                                                                           responsesForPhotos: p.responsesForPhotos == true))
            }
        }
    }
    private func accept(_ text: String, token: UUID) {
        guard ticket == token, !text.isEmpty, let i = library.threads.firstIndex(where: { $0.id == working }) else { return }
        buffer += text
        if library.threads[i].messages.last?.text.isEmpty == true { flushBuffer(); return }
        guard flushTask == nil else { return }
        flushTask = Task { [weak self] in try? await Task.sleep(for:.milliseconds(60)); guard !Task.isCancelled, self?.ticket == token else { return }; self?.flushBuffer() }
    }
    private func flushBuffer() {
        flushTask?.cancel(); flushTask = nil
        guard !buffer.isEmpty, let i = library.threads.firstIndex(where: { $0.id == working }), let m = library.threads[i].messages.indices.last else { return }
        library.threads[i].messages[m].text += buffer; buffer = ""; if Date().timeIntervalSince(lastWrite) > 1 { persist() }
    }
    private func finish(_ token: UUID, _ state: EntryState, _ note: String?, _ info: ReplyInfo? = nil, recordRequest: Bool = true) {
        guard ticket == token, let i = library.threads.firstIndex(where: { $0.id == working }), let m = library.threads[i].messages.indices.last else { return }
        flushBuffer(); library.threads[i].messages[m].elapsed = Date().timeIntervalSince(responseStart); library.threads[i].messages[m].usage = info?.usage; library.threads[i].messages[m].model = info?.model ?? library.threads[i].route.model; library.threads[i].messages[m].state = state; library.threads[i].messages[m].note = note
        library.threads[i].messages[m].interruption = info?.interruption
        if state == .complete, !ephemeral, recordRequest, UIApplication.shared.applicationState != .active {
            scheduleCompletionNotification(thread: library.threads[i], reply: library.threads[i].messages[m])
        }
        defer { inFlightDisclosure = nil }
        if !ephemeral && recordRequest {
            let row = library.threads[i].messages[m]; var route = library.threads[i].route
            route = ChatRoute(providerID:route.providerID,providerName:route.providerName,model:row.model ?? route.model)
            var b = library.workbench ?? Workbench(); let prior = b.month.compactMap(b.estimate).reduce(0,+)
            b.events.append(.init(id:row.versions?.requestID ?? row.id,date:Date(),route:route,tokens:row.usage,disclosure:state == .complete || info != nil ? inFlightDisclosure : nil)); library.workbench = b
            if b.budget > 0 && prior < b.budget && b.month.compactMap(b.estimate).reduce(0,+) >= b.budget { notice = "Estimated spending reached your monthly budget." }
        }
        if library.threads[i].messages[m].versions != nil {
            library.threads[i].messages[m].finishAlternative(success: state == .complete)
            if state != .complete { notice = note ?? "The previous answer was kept." }
        }
        library.threads[i].updated = Date(); ticket = nil; working = nil; response = nil; persist()
        if UIAccessibility.isVoiceOverRunning { UIAccessibility.post(notification:.announcement,argument: state == .complete ? "Reply complete" : (note ?? "Reply stopped")) }
    }
    private func scheduleCompletionNotification(thread: ChatThread, reply: Entry) {
        guard let request = completionNotification(thread: thread, reply: reply) else { return }
        UNUserNotificationCenter.current().add(request) { _ in }
    }
    func completionNotification(thread: ChatThread, reply: Entry) -> UNNotificationRequest? {
        guard !locked, !ephemeral, reply.state == .complete, reply.role == .assistant,
              preferences.bool(forKey: "notifications.replyCompletion"), canAccess(thread.project) else { return nil }
        let hideText = (preferences.object(forKey: "privacy.hideReplyTextInNotifications") as? Bool ?? true)
            || preferences.bool(forKey: "lockLibrary")
            || thread.project.map { projectPrivacy.protectedProjects.contains($0) } == true
        let content = UNMutableNotificationContent()
        content.title = "Permuse reply ready"
        let preview = reply.text.trimmingCharacters(in: .whitespacesAndNewlines)
        content.body = hideText || preview.isEmpty ? "Your reply is ready to view." : String(preview.prefix(180))
        content.sound = .default
        content.userInfo = ["threadID": thread.id.uuidString]
        return UNNotificationRequest(identifier: "reply-\(reply.id)", content: content, trigger: nil)
    }
    func stop() {
        guard let ticket else { return }
        let reachedProvider = !resolvingLiveContext
        resolvingLiveContext = false; response?.cancel(); finish(ticket,.stopped,"Stopped by you.", recordRequest: reachedProvider)
    }
    private func safe(_ error: Error) -> String {
        if let e = error as? PortalError { return e.localizedDescription }; if let e = error as? KeychainVault.VaultError { return e.localizedDescription }
        if let e = error as? URLError { switch e.code { case .notConnectedToInternet: return "You’re offline. Reconnect and try again."; case .timedOut: return "The provider took too long to respond."; default: return "Could not reach the provider (\(e.code.rawValue)). Check its HTTPS address and your connection." } }
        return "The operation could not be completed. Check the provider and try again."
    }
}
struct LocalFailure: LocalizedError { let message: String; init(_ message: String) { self.message = message }; var errorDescription: String? { message } }

private actor StreamWords { var value = ""; func append(_ part: String) { value += part } }

private extension ReplyInterruption {
    var note: String {
        switch self {
        case .length: return String(localized: "The provider reached its reply length limit. You can ask for a shorter answer.")
        case .contentFilter: return String(localized: "The provider’s content filter stopped this reply.")
        }
    }
}
