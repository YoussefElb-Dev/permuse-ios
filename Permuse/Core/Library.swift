import Foundation

struct Provider: Identifiable, Codable, Equatable {
    var id = UUID(); var name: String; let base: String
    var discovered: [String] = [], manual: [String] = []; var selected: String?
    var favorites: [String]? = nil // Older libraries do not contain model favorites.
    var modelCapabilities: [String: ModelCapabilities]? = nil
    var checked: Date?; var stream = true; var requestUsage: Bool?; var fileParts: Bool?
    var responsesForPhotos: Bool? // Old profiles keep using Chat Completions.
    var photoAPI: String { responsesForPhotos == true ? "Responses" : "Chat Completions" }
    var models: [String] {
        let all = Array(Set(discovered + manual)).sorted()
        let saved = favorites ?? []
        return saved.filter { all.contains($0) } + all.filter { !saved.contains($0) }
    }
    var host: String { URL(string: base)?.host ?? base }
    mutating func useManual(_ raw: String) {
        let model = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { return }; if !manual.contains(model) { manual.append(model) }; selected = model
    }
    mutating func updateCatalog(_ list: [String]) {
        discovered = list; checked = Date()
        if let selected, !models.contains(selected) { self.selected = nil }
        favorites = (favorites ?? []).filter { models.contains($0) }
    }
    mutating func updateCatalog(_ catalog: ModelCatalog) {
        updateCatalog(catalog.models)
        modelCapabilities = catalog.capabilities
    }
    mutating func toggleFavorite(_ model: String) {
        guard models.contains(model) || discovered.contains(model) || manual.contains(model) else { return }
        var saved = favorites ?? []
        if let index = saved.firstIndex(of: model) { saved.remove(at: index) }
        else { saved.append(model) }
        favorites = saved
    }
    func supportsImages(_ model: String) -> Bool? {
        modelCapabilities?[model]?.supportsImages
    }
    func contextWindow(_ model: String) -> Int? { modelCapabilities?[model]?.contextWindow }
}
struct ChatRoute: Codable, Equatable { let providerID: UUID; let providerName: String; let model: String }
enum EntryState: String, Codable { case complete, writing, stopped, failed }
struct StoredUpload: Codable, Equatable {
    let id: UUID; let name: String; let mime: String
    var isImage: Bool { UploadContent.looksLikeRasterImage(mime: mime, filename: name) }
}
struct Entry: Identifiable, Codable, Equatable {
    var id = UUID(); let role: Role; var text: String; var state: EntryState = .complete; var note: String?
    var photoIDs: [UUID]; var model: String?; var usage: TokenUsage?; var elapsed: Double?; var upload: StoredUpload?
    var interruption: ReplyInterruption?
    var versions: ReplyVersions?
    var replyScope: ReplyScope?
    var imageID: UUID? {
        get { photoIDs.first }
        set { photoIDs = newValue.map { [$0] } ?? [] }
    }

    init(id: UUID = UUID(), role: Role, text: String, state: EntryState = .complete, note: String? = nil,
         imageID: UUID? = nil, photoIDs: [UUID] = [], model: String? = nil, usage: TokenUsage? = nil,
         elapsed: Double? = nil, upload: StoredUpload? = nil, interruption: ReplyInterruption? = nil) {
        self.id = id; self.role = role; self.text = text; self.state = state; self.note = note
        self.photoIDs = photoIDs.isEmpty ? imageID.map { [$0] } ?? [] : photoIDs
        self.model = model; self.usage = usage; self.elapsed = elapsed; self.upload = upload; self.interruption = interruption
    }

    private enum CodingKeys: String, CodingKey {
        case versions, replyScope
        case id, role, text, state, note, imageID, photoIDs, model, usage, elapsed, upload, interruption
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        role = try c.decode(Role.self, forKey: .role); text = try c.decode(String.self, forKey: .text)
        state = try c.decodeIfPresent(EntryState.self, forKey: .state) ?? .complete
        note = try c.decodeIfPresent(String.self, forKey: .note)
        let legacy = try c.decodeIfPresent(UUID.self, forKey: .imageID)
        let saved = try c.decodeIfPresent([UUID].self, forKey: .photoIDs) ?? []
        photoIDs = saved.isEmpty ? legacy.map { [$0] } ?? [] : saved
        model = try c.decodeIfPresent(String.self, forKey: .model); usage = try c.decodeIfPresent(TokenUsage.self, forKey: .usage)
        elapsed = try c.decodeIfPresent(Double.self, forKey: .elapsed); upload = try c.decodeIfPresent(StoredUpload.self, forKey: .upload)
        interruption = try c.decodeIfPresent(ReplyInterruption.self, forKey: .interruption)
        versions = try c.decodeIfPresent(ReplyVersions.self, forKey: .versions)
        replyScope = try c.decodeIfPresent(ReplyScope.self, forKey: .replyScope)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(role, forKey: .role); try c.encode(text, forKey: .text)
        try c.encode(state, forKey: .state); try c.encodeIfPresent(note, forKey: .note)
        try c.encodeIfPresent(imageID, forKey: .imageID); try c.encode(photoIDs, forKey: .photoIDs)
        try c.encodeIfPresent(model, forKey: .model)
        try c.encodeIfPresent(usage, forKey: .usage); try c.encodeIfPresent(elapsed, forKey: .elapsed)
        try c.encodeIfPresent(upload, forKey: .upload); try c.encodeIfPresent(interruption, forKey: .interruption)
        try c.encodeIfPresent(versions, forKey: .versions)
        try c.encodeIfPresent(replyScope, forKey: .replyScope)
    }

    var canContinueInDraft: Bool {
        role == .assistant && state == .stopped && interruption == .length && !text.isEmpty
    }
}
struct ChatThread: Identifiable, Codable, Equatable {
    var followUps: [QueuedPrompt]? = nil
    var expiresAt: Date? = nil
    var suspendedBranch: SuspendedBranch? = nil
    var pinned: Bool? = nil // Older libraries omit this key.
    var labels: [String]? = nil // Older libraries do not contain conversation labels.
    var scrollAnchor: UUID? = nil
    var lastReadEntry: UUID? = nil
    var reasoningEffort: ReasoningEffort? = nil // Missing in older libraries; nil is the provider default.
    var instructions: String? = nil
    var isRevision: Bool?; var project: UUID?; var forkEntry: UUID?; var parent: UUID? = nil; var sharedText: String? = nil
    var id = UUID(); var route: ChatRoute; var title = "New conversation"; var updated = Date(); var messages: [Entry] = []
    var context: [Turn] { messages.compactMap { entry in
        guard entry.state == .complete, !entry.text.isEmpty else { return nil }; return Turn(role:entry.role, content:entry.text)
    } }
}
struct PrivateDraftNote: Identifiable, Codable, Equatable {
    var id = UUID(); let threadID: UUID?, projectID: UUID?, title: String, text: String
}
struct Library: Codable, Equatable {
    // Separate from every active collection, but committed atomically in the protected manifest.
    var shelved: [ShelvedConversation]? = nil
    // Optional for existing libraries. Never read by request construction or transcript export.
    var privateNotes: [PrivateDraftNote]? = nil
    var version = 1; var providers: [Provider] = []; var chosen: UUID?; var threads: [ChatThread] = []; var lastThread: UUID?
    var presets: [ModelPreset]?; var workbench: Workbench?; var driveGrants: [DriveGrant]?
    var draftText: [String: String]? = nil // Drafts survive a background/termination cycle without storing secrets.
    var draftPhotos: [String: [UUID]]? = nil
    var draftUploads: [String: StoredUpload]? = nil
    mutating func recover() {
        for t in threads.indices {
            for m in threads[t].messages.indices where threads[t].messages[m].state == .writing {
                threads[t].messages[m].state = .stopped
                threads[t].messages[m].note = "Interrupted when the app closed."
                threads[t].messages[m].finishAlternative(success: false)
            }
        }
    }
}
