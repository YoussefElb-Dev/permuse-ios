import Foundation

struct Provider: Identifiable, Codable, Equatable {
    var id = UUID(); var name: String; let base: String
    var discovered: [String] = [], manual: [String] = []; var selected: String?
    var checked: Date?; var stream = true
    var models: [String] { Array(Set(discovered + manual)).sorted() }
    var host: String { URL(string: base)?.host ?? base }
    mutating func useManual(_ raw: String) {
        let model = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { return }; if !manual.contains(model) { manual.append(model) }; selected = model
    }
    mutating func updateCatalog(_ list: [String]) {
        discovered = list; checked = Date()
        if let selected, !manual.contains(selected), !discovered.contains(selected) { self.selected = nil }
    }
}
struct ChatRoute: Codable, Equatable { let providerID: UUID; let providerName: String; let model: String }
enum EntryState: String, Codable { case complete, writing, stopped, failed }
struct Entry: Identifiable, Codable, Equatable {
    var id = UUID(); let role: Role; var text: String; var images: [ImageAttachment] = []; var state: EntryState = .complete; var note: String?

    private enum CodingKeys: String, CodingKey { case id, role, text, images, state, note }

    init(id: UUID = UUID(), role: Role, text: String, images: [ImageAttachment] = [], state: EntryState = .complete, note: String? = nil) {
        self.id = id; self.role = role; self.text = text; self.images = images; self.state = state; self.note = note
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        role = try values.decode(Role.self, forKey: .role)
        text = try values.decode(String.self, forKey: .text)
        images = try values.decodeIfPresent([ImageAttachment].self, forKey: .images) ?? []
        state = try values.decodeIfPresent(EntryState.self, forKey: .state) ?? .complete
        note = try values.decodeIfPresent(String.self, forKey: .note)
    }
}
struct ChatThread: Identifiable, Codable, Equatable {
    var id = UUID(); let route: ChatRoute; var title = "New conversation"; var updated = Date(); var messages: [Entry] = []
    var context: [Turn] { messages.compactMap { entry in
        guard entry.state == .complete, !entry.text.isEmpty || !entry.images.isEmpty else { return nil }; return Turn(role:entry.role, content:entry.text, images:entry.images)
    } }
}
struct Library: Codable, Equatable {
    var version = 1; var providers: [Provider] = []; var chosen: UUID?; var threads: [ChatThread] = []; var lastThread: UUID?
    mutating func recover() {
        if let chosen, !providers.contains(where:{ $0.id == chosen }) { self.chosen = providers.first?.id }
        if let lastThread, !threads.contains(where:{ $0.id == lastThread }) { self.lastThread = nil }
        for t in threads.indices {
            for m in threads[t].messages.indices where threads[t].messages[m].state == .writing {
                threads[t].messages[m].state = .stopped
                threads[t].messages[m].note = "Interrupted when the app closed."
            }
        }
    }
}
