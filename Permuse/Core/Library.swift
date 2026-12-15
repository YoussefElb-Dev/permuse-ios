import Foundation

struct Provider: Identifiable, Codable, Equatable {
    var id = UUID(); var name: String; let base: String
    var discovered: [String] = [], manual: [String] = []; var selected: String?
    var checked: Date?; var stream = true; var requestUsage: Bool?; var fileParts: Bool?
    var models: [String] { Array(Set(discovered + manual)).sorted() }
    var host: String { URL(string: base)?.host ?? base }
    mutating func useManual(_ raw: String) {
        let model = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { return }; if !manual.contains(model) { manual.append(model) }; selected = model
    }
    mutating func updateCatalog(_ list: [String]) {
        discovered = list; checked = Date()
        if !models.contains(selected ?? "") { selected = models.first }
    }
}
struct ChatRoute: Codable, Equatable { let providerID: UUID; let providerName: String; let model: String }
enum EntryState: String, Codable { case complete, writing, stopped, failed }
struct StoredUpload: Codable, Equatable { let id: UUID; let name: String; let mime: String }
struct Entry: Identifiable, Codable, Equatable {
    var id = UUID(); let role: Role; var text: String; var state: EntryState = .complete; var note: String?
    var imageID: UUID?; var model: String?; var usage: TokenUsage?; var elapsed: Double?; var upload: StoredUpload?
    var interruption: ReplyInterruption?
    var canContinueInDraft: Bool {
        role == .assistant && state == .stopped && interruption == .length && !text.isEmpty
    }
}
struct ChatThread: Identifiable, Codable, Equatable {
    var pinned: Bool? = nil // Older libraries omit this key.
    var reasoningEffort: ReasoningEffort? = nil // Missing in older libraries; nil is the provider default.
    var instructions: String? = nil
    var isRevision: Bool?; var project: UUID?; var forkEntry: UUID?; var parent: UUID? = nil; var sharedText: String? = nil
    var id = UUID(); var route: ChatRoute; var title = "New conversation"; var updated = Date(); var messages: [Entry] = []
    var context: [Turn] { messages.compactMap { entry in
        guard entry.state == .complete, !entry.text.isEmpty else { return nil }; return Turn(role:entry.role, content:entry.text)
    } }
}
struct Library: Codable, Equatable {
    var version = 1; var providers: [Provider] = []; var chosen: UUID?; var threads: [ChatThread] = []; var lastThread: UUID?
    var presets: [ModelPreset]?; var workbench: Workbench?; var driveGrants: [DriveGrant]?
    mutating func recover() {
        for t in threads.indices {
            for m in threads[t].messages.indices where threads[t].messages[m].state == .writing {
                threads[t].messages[m].state = .stopped
                threads[t].messages[m].note = "Interrupted when the app closed."
            }
        }
    }
}
