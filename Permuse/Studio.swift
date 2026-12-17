import Foundation
import SwiftUI
import UIKit
import LocalAuthentication
import UserNotifications

@MainActor final class Studio: ObservableObject {
    enum Tab: Hashable { case chat, images, explore, library, providers }
    @Published private(set) var library: Library
    @Published var tab: Tab = .chat
    @Published var focusLibrarySearch = false
    @Published var assistantSheet: AssistantDestination?
    @Published var excludedTurnIDs = Set<UUID>()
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
    lazy var skills = AssistantSkillsStore(folder:disk.folder.appendingPathComponent("AssistantSkills",isDirectory:true))
    private static let liveLocationKey = "chat.autoLiveLocation"
    private let preferences: UserDefaults
    private let liveContext: LiveContextProviding
    var pendingToolFromChat: AssistantDestination?
    func showAssistant(_ destination: AssistantDestination) {
        if destination == .images { tab = .images } else { assistantSheet = destination }
    }
    func runCommand(_ command: AssistantCommand) {
        guard !locked, !ephemeral, library.lastThread == thread?.id else {return}
        if command.destination == .images { imagePromptSeed = command.input } else { assistantInput = command.input }
        draft = ""; showAssistant(command.destination)
    }
    @Published private(set) var working: UUID?
    @Published private(set) var scanning = Set<UUID>()
    @Published private(set) var discoveryNotes: [UUID:String] = [:]
    @Published var notice: String?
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
        assistantSheet = nil; pendingToolFromChat = nil; imagePromptSeed = nil; assistantInput = nil
        if let working,library.threads.first(where:{$0.id==working}).map({projectPrivacy.protectedProjects.contains($0.project ?? UUID())}) == true {stop()}
        checkpoint()
        for t in library.threads where projectPrivacy.protectedProjects.contains(t.project ?? UUID()) {
            photoDrafts[t.id.uuidString] = nil; uploadDrafts[t.id.uuidString] = nil
        }
        let wasProtected = thread.map { projectPrivacy.protectedProjects.contains($0.project ?? UUID()) } == true
        unlockedProjects.removeAll(); privacyEpoch += 1
        if wasProtected {
            library.lastThread = nil; focusEntry = nil
            if ephemeral { draftPhotos = photoDrafts["new"] ?? []; uploadDraft = uploadDrafts["new"] }
            else { loadDraftAttachments() }
            draft = drafts["new"] ?? ""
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
    @Published var draft = "" { didSet { scheduleDraftSave() } }
    @Published var showDraftSwitchConfirmation = false
    @Published var draftPhotos: [Data] = [] { didSet { scheduleDraftSave() } }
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

    private var photoDrafts: [String:[Data]] = [:]
    private var pendingInstructions: String?
    private var responseStart = Date()
    @Published private var pendingEffort: ReasoningEffort?
    private var drafts: [String:String] = [:]
    private enum DraftSwitchDestination { case thread(UUID?), newChat }
    private var draftSwitchDestination: DraftSwitchDestination?
    private var hasUnsentDraft: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !draftPhotos.isEmpty || uploadDraft != nil }
    private var draftSwitchNeedsDiscard = false
    let disk: ShelfDisk, vault: TokenVault, client: PortalServing
    private var jobs: [UUID:Task<Void,Never>] = [:], generations: [UUID:UUID] = [:], checkedThisSession = Set<UUID>()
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
            draft = ""; draftPhotos = []; uploadDraft = nil; sharedDrafts.removeAll()
            pendingInstructions = nil; pendingEffort = nil; focusEntry = nil
            excludedTurnIDs.removeAll(); includeInstructions = true
            assistantSheet = nil; pendingToolFromChat = nil; imagePromptSeed = nil; assistantInput = nil
            unlockedProjects.removeAll(); privacyEpoch += 1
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
    var canSend: Bool { !locked && !draftAttachmentsUnavailable && (library.lastThread == nil || thread != nil) && working == nil && !preparingBrief && routeProvider != nil && routeModel != nil && (!draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || !draftPhotos.isEmpty || uploadDraft != nil) }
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
    @discardableResult func persist() -> Bool {
        guard !locked else { return false }
        guard !ephemeral else { return true }
        let previousPhotoIDs = photoDraftIDs, previousUploadRefs = uploadDraftRefs
        let previousPhotos = photoDrafts, previousUploads = uploadDrafts
        do {
            if canAccessCurrentDraft {
                drafts[draftKey] = draft.isEmpty ? nil : draft
                if !draftAttachmentsUnavailable { try persistDraftAttachments(for: draftKey, photos: draftPhotos, upload: uploadDraft) }
            }
            var candidate = library
            candidate.draftText = drafts.isEmpty ? nil : drafts
            candidate.draftPhotos = photoDraftIDs.isEmpty ? nil : photoDraftIDs
            candidate.draftUploads = uploadDraftRefs.isEmpty ? nil : uploadDraftRefs
            try disk.save(candidate)
            removeReplacedDraftAttachments(from: library, keeping: candidate)
            library = candidate; lastWrite = Date()
            return true
        } catch {
            let oldPhotos = Set(previousPhotoIDs.values.flatMap { $0 })
            disk.removeDraftImages(photoDraftIDs.values.flatMap { $0 }.filter { !oldPhotos.contains($0) })
            let oldUploads = Set(previousUploadRefs.values.map(\.id))
            for ref in uploadDraftRefs.values where !oldUploads.contains(ref.id) { disk.removeDraftUpload(ref) }
            photoDraftIDs = previousPhotoIDs; uploadDraftRefs = previousUploadRefs
            photoDrafts = previousPhotos; uploadDrafts = previousUploads
            notice = "Could not save the library or draft attachments. Your changes are still in memory. Check device storage and unlock the phone before closing Permuse."
            return false
        }
    }
    private func persistDraftAttachments(for key: String, photos: [Data], upload: UploadContent?) throws {
        var createdPhotos: [UUID] = []
        do {
            let photosChanged = photoDrafts[key] != photos || photoDraftIDs[key] == nil
            if photosChanged {
                for photo in photos { createdPhotos.append(try disk.storeDraftImage(photo)) }
            }
            let previous = uploadDrafts[key]
            let uploadChanged = previous?.name != upload?.name || previous?.mime != upload?.mime || previous?.data != upload?.data
            let nextUpload = uploadChanged ? try upload.map(disk.storeDraftUpload) : uploadDraftRefs[key]
            if photosChanged { photoDraftIDs[key] = createdPhotos.isEmpty ? nil : createdPhotos }
            photoDrafts[key] = photos; uploadDrafts[key] = upload; uploadDraftRefs[key] = nextUpload
        } catch {
            disk.removeDraftImages(createdPhotos)
            throw error
        }
    }
    private func removeReplacedDraftAttachments(from previous: Library, keeping next: Library) {
        let keepPhotos = Set((next.draftPhotos ?? [:]).values.flatMap { $0 })
        disk.removeDraftImages((previous.draftPhotos ?? [:]).values.flatMap { $0 }.filter { !keepPhotos.contains($0) })
        let keepUploads = Set((next.draftUploads ?? [:]).values.map(\.id))
        for ref in (previous.draftUploads ?? [:]).values where !keepUploads.contains(ref.id) { disk.removeDraftUpload(ref) }
    }
    private func discardDraftAttachments(for key: String) {
        photoDraftIDs[key] = nil; uploadDraftRefs[key] = nil
        photoDrafts[key] = nil
        uploadDrafts[key] = nil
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
        for p in library.providers where !checkedThisSession.contains(p.id) && (p.checked ?? .distantPast).timeIntervalSinceNow < -86400 { refresh(p.id) }
    }
    func saveProvider(existing: UUID?, name raw: String, base: String, key: String?, manual: String, stream: Bool, requestUsage: Bool = false, fileParts: Bool = false) throws -> UUID {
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
        if let i = library.providers.firstIndex(where: { $0.id == part.id }) { library.providers[i] = part } else { library.providers.append(part) }
        if library.chosen == nil { library.chosen = part.id }; persist(); refresh(part.id); return part.id
    }
    private func validModel(_ raw: String, allowEmpty: Bool = false) throws -> String {
        let v = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard (allowEmpty || !v.isEmpty), v.count <= 512, !v.contains(where: { $0.isWhitespace || $0.isNewline }) else { throw LocalFailure("Enter the provider’s exact model ID, without spaces (up to 512 characters).") }; return v
    }
    func useModel(_ raw: String, provider id: UUID, manual: Bool = false) throws {
        guard let i = library.providers.firstIndex(where: { $0.id == id }) else { return }
        let value = try validModel(raw)
        if manual { library.providers[i].useManual(value) } else { guard library.providers[i].models.contains(value) else { return }; library.providers[i].selected = value }
        if let ti = library.threads.firstIndex(where: { $0.id == library.lastThread && $0.isRevision != true && $0.sharedText != nil && $0.messages.isEmpty }),canAccess(library.threads[ti].project) {
            library.threads[ti].route = ChatRoute(providerID:id,providerName:library.providers[i].name,model:value)
        }
        library.chosen = id; persist()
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
                guard !Task.isCancelled, generations[id] == gen else { return }; discoveryNotes[id] = safe(error)
            }
            if generations[id] == gen { scanning.remove(id); jobs[id] = nil }
        }
    }
    func deleteProvider(_ id: UUID) throws {
        try vault.remove(id); jobs[id]?.cancel(); jobs[id] = nil; generations[id] = nil; scanning.remove(id); discoveryNotes[id] = nil
        if let w = working, library.threads.first(where: { $0.id == w })?.route.providerID == id { stop() }
        library.presets?.removeAll { $0.route.providerID == id }; library.providers.removeAll { $0.id == id }; if library.chosen == id { library.chosen = library.providers.first?.id }; persist()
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
    func open(_ id: UUID?, restoreDraft: Bool = true) {
        guard !locked else { return }
        if let id, !visibleThreads.contains(where:{$0.id == id}) {notice="Unlock the project to open this conversation.";return}
        let oldKey = draftKey
        rememberSharedText()
        if ephemeral {
            drafts[oldKey] = draft; photoDrafts[oldKey] = draftPhotos; uploadDrafts[oldKey] = uploadDraft
        } else if !persist() { return }
        var photos: [Data] = [], upload: UploadContent?
        let nextKey = id?.uuidString ?? "new"
        if restoreDraft {
            do {
                photos = try photoDrafts[nextKey] ?? (photoDraftIDs[nextKey] ?? []).map(disk.draftImage)
                upload = try uploadDrafts[nextKey] ?? uploadDraftRefs[nextKey].map(disk.draftUpload)
            } catch { notice = "Could not restore draft attachments. Unlock the device and try again."; return }
        }
        if id != library.lastThread { excludedTurnIDs.removeAll(); includeInstructions = true; assistantInput = nil; imagePromptSeed = nil }
        library.lastThread = id
        draftAttachmentsUnavailable = false
        if restoreDraft {
            photoDrafts[nextKey] = photos; uploadDrafts[nextKey] = upload
            uploadDraft = upload; draftPhotos = photos; draft = drafts[nextKey] ?? thread?.sharedText ?? ""
        } else {
            uploadDraft = nil; draftPhotos = []; draft = ""
        }
        tab = .chat; persist()
    }
    func requestOpen(_ id: UUID?) {
        guard id != library.lastThread, hasUnsentDraft else { open(id); return }
        draftSwitchNeedsDiscard = id == library.lastThread
        draftSwitchDestination = .thread(id)
        showDraftSwitchConfirmation = true
    }
    func requestNewChat() {
        guard library.lastThread != nil, hasUnsentDraft else { newChat(); return }
        draftSwitchNeedsDiscard = false
        draftSwitchDestination = .newChat
        showDraftSwitchConfirmation = true
    }
    func resolveDraftSwitch(keepDraft: Bool) {
        guard let destination = draftSwitchDestination else { return }
        draftSwitchDestination = nil
        showDraftSwitchConfirmation = false
        if !keepDraft || draftSwitchNeedsDiscard {
            draftAttachmentsUnavailable = false
            draft = ""; draftPhotos = []; uploadDraft = nil
            drafts[draftKey] = nil; photoDrafts[draftKey] = nil; uploadDrafts[draftKey] = nil
            discardDraftAttachments(for: draftKey)
        }
        draftSwitchNeedsDiscard = false
        switch destination {
        case .thread(let id): open(id)
        case .newChat:
            newChat()
        }
    }
    func cancelDraftSwitch() {
        draftSwitchDestination = nil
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
    func newChat() { if !ephemeral { skills.discardDraftSkill() }; open(nil) }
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
        if working == id { stop() }; library.workbench?.clips.removeAll { $0.thread == id }; library.threads.removeAll { $0.id == id }; drafts[id.uuidString] = nil
        discardDraftAttachments(for: id.uuidString)
        if library.lastThread == id {
            library.lastThread = nil
            if ephemeral { draftPhotos = photoDrafts["new"] ?? []; uploadDraft = uploadDrafts["new"] }
            else { loadDraftAttachments() }
            draft = drafts["new"] ?? ""
        }
        persist(); if !ephemeral { disk.pruneImages(for:library) }
    }
    @discardableResult func retry(_ entryID: UUID) -> Bool {
        guard !locked, !preparingBrief, !draftAttachmentsUnavailable, working == nil, let threadID = thread?.id,
              let threadIndex = library.threads.firstIndex(where: { $0.id == threadID }),
              let failedIndex = library.threads[threadIndex].messages.firstIndex(where: { $0.id == entryID && $0.role == .assistant && $0.state == .failed }),
              failedIndex == library.threads[threadIndex].messages.indices.last,
              let userIndex = library.threads[threadIndex].messages[..<failedIndex].lastIndex(where: { $0.role == .user }),
              routeProvider != nil, routeModel != nil else { return false }
        let source = library.threads[threadIndex].messages[userIndex]
        let photos: [Data]
        let file: UploadContent?
        do {
            photos = try source.photoIDs.map(loadPhoto)
            file = try source.upload.map { try disk.upload($0) }
        } catch {
            notice = "Could not restore the original attachments for retry."
            return false
        }
        let savedLibrary = library
        let savedDraft = draft, savedPhotos = draftPhotos, savedUpload = uploadDraft
        library.threads[threadIndex].messages.removeSubrange(userIndex...failedIndex)
        draft = source.text
        draftPhotos = photos
        uploadDraft = file
        send()
        guard working == threadID else {
            library = savedLibrary
            draft = savedDraft; draftPhotos = savedPhotos; uploadDraft = savedUpload
            return false
        }
        if let index = library.threads[threadIndex].messages.lastIndex(where: { $0.role == .user }) {
            library.threads[threadIndex].messages[index].id = source.id
        }
        draft = savedDraft; draftPhotos = savedPhotos; uploadDraft = savedUpload
        persist()
        if !ephemeral { disk.pruneImages(for: library) }
        return true
    }
    func deleteSource(_ source:SourceFile) {
        guard !ephemeral, !locked,canAccess(source.project) else {return}
        updateBench { $0.files.removeAll { $0.id == source.id } }
        if !bench.files.contains(where:{$0.id == source.id}) {try? FileManager.default.removeItem(at:SourceImport.location(source,folder:disk.folder).deletingLastPathComponent())}
    }
    func beginDesk(_ desk: Desk) {
        guard canAccess(desk.id) else {return}
        guard let p = routeProvider, let model = routeModel else { notice = "Choose a provider and model first."; return }
        var t = ChatThread(route:.init(providerID:p.id,providerName:p.name,model:model)); t.project = desk.id; t.instructions = desk.instructions; t.title = desk.name; t.sharedText = ""; library.threads.insert(t,at:0); open(t.id)
    }
    func editPrompt(_ entry: Entry) {
        guard let t = thread, let i = t.messages.firstIndex(where:{$0.id == entry.id}), entry.role == .user else { return }
        let photos: [Data], file: UploadContent?
        do { photos = try entry.photoIDs.map(loadPhoto); file = try entry.upload.map(disk.upload) }
        catch { notice = "Could not restore the attachments for this revision."; return }
        var fork = ChatThread(reasoningEffort:t.reasoningEffort,instructions:t.instructions,project:t.project,forkEntry:entry.id,parent:t.id,route:t.route)
        fork.isRevision = true; fork.sharedText = entry.text; fork.messages = Array(t.messages.prefix(i)); fork.title = "Revision · " + t.title; library.threads.insert(fork,at:0); open(fork.id); draft = entry.text
        draftPhotos = photos; uploadDraft = file; persist()
    }
    func bookmark(_ e: Entry, text: String) {
        guard let t = thread else { return }; updateBench { b in if !b.clips.contains(where:{$0.thread == t.id && $0.entry == e.id && $0.text == text}) { b.clips.append(.init(thread:t.id,entry:e.id,text:text)) } }
    }
    func takeShortcut() {
        guard !ephemeral, !locked,
              let data = try? Data(contentsOf:ShortcutDraft.url),
              let item = try? JSONDecoder().decode(ShortcutDraft.self,from:data) else { return }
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
        if let preset { applyPreset(preset) } else { newChat() }
        guard let p = routeProvider,let model = routeModel else { return }
        var t = ChatThread(reasoningEffort:pendingEffort,instructions:pendingInstructions,route:.init(providerID:p.id,providerName:p.name,model:model))
        t.title = "Shortcut draft"
        t.sharedText = item.text
        library.threads.insert(t,at:0)
        open(t.id)
        do {
            try disk.save(library)
            try FileManager.default.removeItem(at:ShortcutDraft.url)
        } catch { notice = "Could not save your shortcut draft. The pending copy was kept." }
    }
    func startBrief(_ text: String) {
        guard let p = routeProvider, let model = routeModel else { return }; var t = ChatThread(route:.init(providerID:p.id,providerName:p.name,model:model)); t.title = "Handoff"; t.sharedText = text; library.threads.insert(t,at:0); open(t.id)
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
    func branch(at entry: UUID, to route: ChatRoute) {
        guard !locked, provider(route.providerID)?.models.contains(route.model) == true, let copy = thread?.branch(through:entry,to:route) else { return }
        library.threads.insert(copy,at:0); open(copy.id)
    }
    func savePreset(_ name: String, instructions: String) {
        guard let p = routeProvider, let model = routeModel, !locked else { return }
        let title = name.trimmingCharacters(in:.whitespacesAndNewlines); guard !title.isEmpty else { return }
        var items = library.presets ?? []; items.append(ModelPreset(name:String(title.prefix(80)),route:.init(providerID:p.id,providerName:p.name,model:model),effort:reasoningEffort,instructions:String(instructions.prefix(8000)))); library.presets = items; persist()
    }
    func removePreset(_ id: UUID) { library.presets?.removeAll { $0.id == id }; persist() }
    func applyPreset(_ preset: ModelPreset) {
        guard !locked,provider(preset.route.providerID) != nil else { return }
        newChat()
        do { try useModel(preset.route.model,provider:preset.route.providerID,manual:true) }
        catch { notice = error.localizedDescription;return }
        pendingEffort = preset.effort
        pendingInstructions = preset.instructions
    }
    func checkInbox() { guard !ephemeral else {return}; sharedDrafts = SharedInbox.pending() }
    func importDraft(_ url: URL) {
        guard !ephemeral, !locked, sharedDrafts.contains(url) else { return }
        do {
            let shared = try String(contentsOf:url,encoding:.utf8)
            // An imported draft is its own conversation; never overwrite a typed draft.
            guard let p = routeProvider, let model = routeModel else { notice = "Choose a provider and model first. Your shared text will stay in the inbox."; return }
            var t = ChatThread(route:.init(providerID:p.id,providerName:p.name,model:model)); t.title = "Shared draft"; t.sharedText = shared
            library.threads.insert(t,at:0); open(t.id); draft = shared; try disk.save(library); try FileManager.default.removeItem(at:url); checkInbox()
        } catch { notice = "Could not import the shared draft." }
    }
    var completeHistory: [Entry] { thread?.messages.filter { $0.state == .complete } ?? [] }
    var includedHistory: [Entry] { completeHistory.filter { !excludedTurnIDs.contains($0.id) } }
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
    func send() {
        guard canSend, let p = routeProvider, let model = routeModel else { return }
        let question = draft.trimmingCharacters(in:.whitespacesAndNewlines)
        guard question.utf8.count <= 100_000 else { notice = "Please shorten this message to 100 KB or less."; return }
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
            let instructions = includeInstructions ? turnInstructions : ""
            let history = includedHistory
            guard !ChatInputSize(instructions: instructions, history: history, question: question).tooLarge else {
                throw LocalFailure("The selected text exceeds 1 MB. Open Send preview and leave out earlier messages, or start a new chat.")
            }
            if !instructions.isEmpty { context.append(Turn(role:.system,content:instructions)) }
            guard uploadDraft == nil && !history.contains(where:{ $0.upload != nil }) || (p.fileParts == true && !ephemeral) else { throw LocalFailure("This conversation includes an original file. Enable file attachments on a compatible provider, or leave the file out in Send preview.") }
            var fileBytes = uploadDraft?.data.count ?? 0
            guard fileBytes <= 32_000_000 else { throw LocalFailure("The original file exceeds 32 MB.") }
            guard draftPhotos.count <= ImagePrompt.maxPhotos else { throw LocalFailure("Attach up to four photos.") }
            var bytes = 0
            func countPhoto(_ data: Data) throws {
                bytes += data.count
                guard bytes < 12_000_000 else { throw LocalFailure("This chat has too many images to send. Leave out earlier messages in Send preview.") }
            }
            // The picker applies its 1 MB limit when importing. Existing photos may be larger.
            for data in draftPhotos { try countPhoto(data) }
            for e in history {
                let images = try e.photoIDs.map { id -> Data in
                    let data = try loadPhoto(id); try countPhoto(data); return data
                }
                let file = try e.upload.map { try disk.upload($0) }; fileBytes += file?.data.count ?? 0
                guard fileBytes <= 32_000_000 else {throw LocalFailure("The files in this conversation exceed 32 MB. Start a new chat or send selected excerpts.")}
                context.append(Turn(role:e.role,content:e.text,images:images,file:file))
            }
            context.append(Turn(role:.user,content:question,images:draftPhotos,file:uploadDraft))
            if let file = uploadDraft { uploadRef = try disk.storeUpload(file) }
            for photo in draftPhotos { attachIDs.append(ephemeral ? UUID() : try disk.storeImage(photo)) }
            chat.sharedText = nil; chat.updated = Date()
            chat.messages.append(Entry(role:.user,text:question,photoIDs:attachIDs,upload:uploadRef))
            chat.messages.append(Entry(role:.assistant,text:"",state:.writing))
            var candidate = library
            if let index = candidate.threads.firstIndex(where: { $0.id == id }) { candidate.threads[index] = chat }
            else { candidate.threads.insert(chat, at: 0) }
            candidate.lastThread = id
            var nextDrafts = drafts, nextPhotos = photoDraftIDs, nextUploads = uploadDraftRefs
            nextDrafts[oldKey] = nil; nextPhotos[oldKey] = nil; nextUploads[oldKey] = nil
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
        excludedTurnIDs.removeAll(); includeInstructions = true
        draft = ""; draftPhotos = []; uploadDraft = nil
        drafts[oldKey] = nil; photoDrafts[oldKey] = nil; uploadDrafts[oldKey] = nil
        responseStart = Date()
        let token = UUID(); ticket = token; working = id
        let wantsLiveLocation = !ephemeral && autoLocationEnabled && LiveLocationIntent.needsLocation(question)
        let wantsLiveWeather = wantsLiveLocation && LiveLocationIntent.needsWeather(question)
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
                let info = try await client.reply(base:base,key:key,model:model,context:requestContext,stream:p.stream,effort:effort,requestUsage:p.requestUsage == true) { [weak self] text in await self?.accept(text,token:token) }
                guard !Task.isCancelled else { return }
                if let reason = info.interruption { self.finish(token, .stopped, reason.note, info) }
                else { self.finish(token, .complete, nil, info) }
            } catch {
                guard !Task.isCancelled, self.ticket == token else { return }; self.finish(token,.failed,self.safe(error))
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
        if !ephemeral && recordRequest {
            let row = library.threads[i].messages[m]; var route = library.threads[i].route
            route = ChatRoute(providerID:route.providerID,providerName:route.providerName,model:row.model ?? route.model)
            var b = library.workbench ?? Workbench(); let prior = b.month.compactMap(b.estimate).reduce(0,+)
            b.events.append(.init(id:row.id,date:Date(),route:route,tokens:row.usage)); library.workbench = b
            if b.budget > 0 && prior < b.budget && b.month.compactMap(b.estimate).reduce(0,+) >= b.budget { notice = "Estimated spending reached your monthly budget." }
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
