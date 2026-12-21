import Foundation

@MainActor extension Studio {
    var canManageConversations: Bool { !locked && !ephemeral && !recoveryNeeded }

    func visibleShelf(_ shelf: ConversationShelf) -> [ShelvedConversation] {
        guard canManageConversations else { return [] }
        return (library.shelved ?? []).filter {
            $0.shelf == shelf && canAccess($0.thread.project)
        }.sorted { $0.movedAt > $1.movedAt }
    }

    func isProtectedConversation(_ chat: ChatThread) -> Bool {
        guard let project = chat.project else { return false }
        return projectPrivacy.protectedProjects.contains(project)
    }

    private var lifecycleReady: Bool {
        canManageConversations && working == nil && !preparingBrief && !resolvingLiveContext && !showDraftSwitchConfirmation
    }

    // One main-actor writer, no suspension between access check, composer checkpoint,
    // manifest replacement and cache publication. Never prune on a failed write.
    @discardableResult private func commitLifecycle(_ change: (inout Library) throws -> Void) -> Bool {
        guard lifecycleReady else {
            notice = "Finish the current action before changing conversations."
            return false
        }
        guard persist() else { return false }
        var candidate = library
        do {
            try change(&candidate)
            if candidate.lastThread != library.lastThread {
                // Do not switch into an unreadable parked composer.
                for id in candidate.draftPhotos?["new"] ?? [] { _ = try disk.draftImage(id) }
                if let file = candidate.draftUploads?["new"] { _ = try disk.draftUpload(file) }
            }
            try disk.save(candidate)
            publishLifecycle(candidate)
            return true
        } catch {
            notice = "Could not change conversations. Check access and available storage. Your conversations were kept."
            return false
        }
    }

    @discardableResult func archiveConversation(_ id: UUID) -> Bool {
        guard visibleThreads.contains(where: { $0.id == id }) else { return false }
        return commitLifecycle { try $0.shelve(id, as: .archive, at: Date()) }
    }

    @discardableResult func moveToRecentlyDeleted(_ id: UUID, fromArchive: Bool = false) -> Bool {
        if fromArchive {
            guard visibleShelf(.archive).contains(where: { $0.id == id }) else { return false }
            return commitLifecycle { try $0.trashArchive(id, at: Date()) }
        }
        guard visibleThreads.contains(where: { $0.id == id }) else { return false }
        return commitLifecycle { try $0.shelve(id, as: .trash, at: Date()) }
    }

    @discardableResult func restoreShelved(_ id: UUID) -> Bool {
        guard let item = library.shelved?.first(where: { $0.id == id }), canAccess(item.thread.project) else { return false }
        return commitLifecycle { try $0.restoreConversation(id) }
    }

    @discardableResult func purgeDeleted(_ id: UUID) -> Bool {
        guard let item = visibleShelf(.trash).first(where: { $0.id == id }),
              !isProtectedConversation(item.thread),
              commitLifecycle({ try $0.purgeConversation(id) }) else { return false }
        do { try disk.removePurgedFiles(item, keeping: library) }
        catch { notice = "Conversation permanently deleted. Some files were retained for recovery or could not be removed." }
        return true
    }

    @discardableResult func setConversationExpiry(_ id: UUID, deadline: Date?) -> Bool {
        guard let chat = visibleThreads.first(where: { $0.id == id }),
              deadline == nil || !isProtectedConversation(chat) else { return false }
        return commitLifecycle { candidate in
            guard let index = candidate.threads.firstIndex(where: { $0.id == id }) else { throw LifecycleFailure.conflict }
            candidate.threads[index].expiresAt = deadline
        }
    }

    // A deadline is an opt-in move, not a retention timer or an automatic purge.
    func runConversationExpiry(now: Date = Date()) {
        guard lifecycleReady else { return }
        let due = visibleThreads.filter { $0.isExpired(at: now) && !isProtectedConversation($0) }
        let archived = visibleShelf(.archive).filter { $0.thread.isExpired(at: now) && !isProtectedConversation($0.thread) }
        guard !due.isEmpty || !archived.isEmpty else { return }
        if commitLifecycle({ candidate in
            for chat in due { try candidate.shelve(chat.id, as: .trash, at: now) }
            for item in archived { try candidate.trashArchive(item.id, at: now) }
        }) {
            notice = "Expired conversations moved to Recently Deleted. Restore them from Library."
        }
    }
}
