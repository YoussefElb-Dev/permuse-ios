import Foundation

enum ConversationShelf: String, Codable, Identifiable {
    case archive = "Archive"
    case trash = "Recently Deleted"
    var id: Self { self }
}

struct SuspendedBranch: Codable, Equatable {
    let parent: UUID
    let fork: UUID?
}

struct ShelvedConversation: Codable, Identifiable, Equatable {
    var thread: ChatThread
    var shelf: ConversationShelf
    var movedAt: Date
    let text: String?
    let photos: [UUID]?
    let upload: StoredUpload?
    let clips: [Clip]
    let notes: [PrivateDraftNote]
    var id: UUID { thread.id }
}

enum LifecycleFailure: LocalizedError {
    case conflict
    var errorDescription: String? { "Conversation unavailable or changed. Check the library and try again." }
}

extension ChatThread {
    fileprivate mutating func detachPurgedParent(_ id: UUID) {
        if parent == id { parent = nil; forkEntry = nil }
        if suspendedBranch?.parent == id { suspendedBranch = nil }
    }

    func isExpired(at now: Date) -> Bool {
        guard let deadline = expiresAt else { return false }
        return deadline <= now
    }
}

extension Library {
    mutating func trashArchive(_ id: UUID, at now: Date) throws {
        guard let i = shelved?.firstIndex(where: { $0.id == id }), shelved?[i].shelf == .archive
        else { throw LifecycleFailure.conflict }
        shelved?[i].shelf = .trash
        shelved?[i].movedAt = now
        shelved?[i].thread.expiresAt = nil
    }

    mutating func purgeConversation(_ id: UUID) throws {
        guard let i = shelved?.firstIndex(where: { $0.id == id }), let item = shelved?[i],
              item.shelf == .trash, shelved?.filter({ $0.id == id }).count == 1,
              !threads.contains(where: { $0.id == id }) else { throw LifecycleFailure.conflict }
        shelved?.remove(at: i)
        if shelved?.isEmpty == true { shelved = nil }
        for j in threads.indices { threads[j].detachPurgedParent(id) }
        for j in (shelved ?? []).indices { shelved?[j].thread.detachPurgedParent(id) }
    }

    mutating func shelve(_ id: UUID, as shelf: ConversationShelf, at now: Date) throws {
        guard let index = threads.firstIndex(where: { $0.id == id }),
              threads.filter({ $0.id == id }).count == 1,
              shelved?.contains(where: { $0.id == id }) != true,
              !threads[index].messages.contains(where: { $0.state == .writing }),
              threads.allSatisfy({ $0.parent != id || $0.project == threads[index].project })
        else { throw LifecycleFailure.conflict }
        var thread = threads.remove(at: index)
        if shelf == .trash { thread.expiresAt = nil }
        let key = id.uuidString
        let item = ShelvedConversation(thread: thread, shelf: shelf, movedAt: now,
                                        text: draftText?[key], photos: draftPhotos?[key], upload: draftUploads?[key],
                                        clips: (workbench?.clips ?? []).filter { $0.thread == id },
                                        notes: (privateNotes ?? []).filter { $0.threadID == id })
        if shelved == nil { shelved = [] }
        shelved?.append(item)
        if lastThread == id { lastThread = nil }
        draftText?[key] = nil; draftPhotos?[key] = nil; draftUploads?[key] = nil
        workbench?.clips.removeAll { $0.thread == id }
        privateNotes?.removeAll { $0.threadID == id }
        if privateNotes?.isEmpty == true { privateNotes = nil }
        reconcileBranches()
    }

    mutating func restoreConversation(_ id: UUID) throws {
        let key = id.uuidString
        guard let index = shelved?.firstIndex(where: { $0.id == id }), let item = shelved?[index],
              shelved?.filter({ $0.id == id }).count == 1,
              !threads.contains(where: { $0.id == id }), draftText?[key] == nil,
              draftPhotos?[key] == nil, draftUploads?[key] == nil else { throw LifecycleFailure.conflict }
        shelved?.remove(at: index)
        if shelved?.isEmpty == true { shelved = nil }
        threads.append(item.thread)
        if let text = item.text { if draftText == nil { draftText = [:] }; draftText?[key] = text }
        if let photos = item.photos { if draftPhotos == nil { draftPhotos = [:] }; draftPhotos?[key] = photos }
        if let upload = item.upload { if draftUploads == nil { draftUploads = [:] }; draftUploads?[key] = upload }
        if !item.clips.isEmpty {
            if workbench == nil { workbench = Workbench() }
            workbench?.clips.append(contentsOf: item.clips)
        }
        if !item.notes.isEmpty { privateNotes = (privateNotes ?? []) + item.notes }
        reconcileBranches()
    }

    // A dangling parent invalidates portable backups. Keep the association local until
    // both ends return, in either order. A branch owns its copied transcript independently.
    private mutating func reconcileBranches() {
        let hidden = Set((shelved ?? []).map(\.id))
        let active = Set(threads.map(\.id))
        for i in threads.indices {
            if let parent = threads[i].parent, hidden.contains(parent) {
                let link = SuspendedBranch(parent: parent, fork: threads[i].forkEntry)
                threads[i].suspendedBranch = link
                threads[i].parent = nil; threads[i].forkEntry = nil
            } else if let link = threads[i].suspendedBranch, active.contains(link.parent) {
                threads[i].parent = link.parent; threads[i].forkEntry = link.fork
                threads[i].suspendedBranch = nil
            }
        }
    }
}
