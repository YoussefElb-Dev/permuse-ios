import Foundation

struct QueuedPrompt: Identifiable, Codable, Equatable {
    var id = UUID()
    var text: String
}

enum ComposerShortcut: String, CaseIterable, Identifiable {
    case photos, effort, voice, favorites
    var id: String { rawValue }
    static let standard = "photos,effort,voice"

    /// Bring neighboring glyphs six points closer. Cap the shift for extra shortcuts.
    static func glyphShift(index: Int, count: Int) -> CGFloat {
        guard count > 1 else { return 0 }
        let midpoint = CGFloat(count - 1) / 2
        return (midpoint - CGFloat(index)) * min(6, 6 / midpoint)
    }

    static func visible(_ raw: String) -> [Self] {
        var seen = Set<Self>()
        return raw.split(separator: ",").compactMap { Self(rawValue: String($0)) }
            .filter { seen.insert($0).inserted }
    }
}

/// Only the active response participates in the transcript and outgoing history.
/// The entry ID stays stable for branches, bookmarks and scroll anchors.
struct ReplyVersion: Codable, Equatable {
    let requestID: UUID
    let scope: ReplyScope?
    let text: String
    let model: String?
    let usage: TokenUsage?
    let elapsed: Double?
}

struct ReplyVersions: Codable, Equatable {
    var others: [ReplyVersion] = []
    var index = 0
    var requestID: UUID
}

/// Remember exclusions without duplicating prompt text, files or live location.
struct ReplyScope: Codable, Equatable {
    let omitted: Set<UUID>
    let instructions: Bool
    let condensed: Bool
}

extension Entry {
    private var snapshot: ReplyVersion {
        ReplyVersion(requestID: versions?.requestID ?? id, scope: replyScope, text: text, model: model, usage: usage, elapsed: elapsed)
    }

    private mutating func display(_ version: ReplyVersion) {
        replyScope = version.scope
        text = version.text
        model = version.model
        usage = version.usage
        elapsed = version.elapsed
        state = .complete
        note = nil
        interruption = nil
    }

    mutating func beginAlternative() {
        guard role == .assistant, state == .complete else { return }
        var list = versions ?? ReplyVersions(requestID: id)
        list.index = min(max(0, list.index), list.others.count)
        list.others.insert(snapshot, at: list.index)
        list.requestID = UUID()
        versions = list
        text = ""
        usage = nil
        elapsed = nil
        note = nil
        state = .writing
    }

    /// Called after completion and during crash recovery.
    mutating func finishAlternative(success: Bool) {
        guard var list = versions, !list.others.isEmpty else { return }
        if success {
            list.index = list.others.count
        } else {
            list.index = min(max(0, list.index), list.others.count - 1)
            let prior = list.others.remove(at: list.index)
            list.requestID = prior.requestID
            display(prior)
        }
        versions = list.others.isEmpty ? nil : list
    }

    mutating func selectAlternative(_ position: Int) {
        guard role == .assistant, state == .complete, var list = versions,
              (0...list.others.count).contains(position), (0...list.others.count).contains(list.index),
              list.index != position else { return }
        list.others.insert(snapshot, at: list.index)
        let next = list.others.remove(at: position)
        list.index = position
        list.requestID = next.requestID
        display(next)
        versions = list
    }
}
