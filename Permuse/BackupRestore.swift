import Foundation

extension BackupScope {
    /// nil creates a fresh project for an unprotected project archive, or imports unassigned chats.
    /// Protection is stored outside Library in this app. Never publish private data first and
    /// then attempt to establish a lock: require a previously protected, unlocked destination.
    func plan(into original: Library, project destination: UUID?, privacy: ProjectPrivacy, unlocked: Set<UUID>) throws -> BackupRestore {
        try validate()
        if let destination {
            guard original.workbench?.desks.contains(where: { $0.id == destination }) == true,
                  privacy.allows(destination, unlockedProjects: unlocked) else { throw BackupFailure.unavailable }
        }
        if project?.protected == true {
            guard let destination, privacy.protectedProjects.contains(destination), unlocked.contains(destination) else { throw BackupFailure.unavailable }
        }
        var candidate = original, projectID = destination
        if let project, projectID == nil {
            var bench = candidate.workbench ?? Workbench()
            let desk = Desk(name: project.name, instructions: project.instructions)
            bench.desks.append(desk); candidate.workbench = bench; projectID = desk.id
        }
        let threadIDs = Dictionary(uniqueKeysWithValues: threads.map { ($0.id, UUID()) })
        let attachments = Dictionary(uniqueKeysWithValues: blobs.map { ($0.ref, Ref(kind: $0.ref.kind, id: UUID())) })
        // Entry IDs can be shared between branch prefixes. Map them per owning transcript.
        let entries = Dictionary(uniqueKeysWithValues: threads.map { ($0.id, Dictionary(uniqueKeysWithValues: $0.messages.map { ($0.id, UUID()) })) })
        func blob(_ id: UUID, _ kind: Kind) throws -> UUID {
            guard let result = attachments[Ref(kind: kind, id: id)] else { throw BackupFailure.invalidArchive }; return result.id
        }
        func upload(_ u: StoredUpload?, _ kind: Kind) throws -> StoredUpload? {
            try u.map { StoredUpload(id: try blob($0.id, kind), name: $0.name, mime: $0.mime) }
        }
        for t in threads {
            guard let id = threadIDs[t.id] else { throw BackupFailure.invalidArchive }
            let route = ChatRoute(providerID: UUID(), providerName: "Not connected", model: t.model)
            guard !original.providers.contains(where: { $0.id == route.providerID }) else { throw BackupFailure.invalidArchive }
            var copy = ChatThread(instructions: t.instructions, isRevision: t.revision, project: projectID,
                                  id: id, route: route, title: t.title, updated: t.updated)
            if let p = t.parent, let fork = t.fork { copy.parent = threadIDs[p]; copy.forkEntry = entries[p]?[fork] }
            copy.messages = try t.messages.map { m in
                guard let message = entries[t.id]?[m.id] else { throw BackupFailure.invalidArchive }
                return Entry(id: message, role: m.role, text: m.text, state: m.state,
                             photoIDs: try m.photos.map { try blob($0, .photo) }, model: m.model, upload: try upload(m.upload, .file))
            }
            candidate.threads.append(copy)
            if let draft = t.draft { if candidate.draftText == nil { candidate.draftText = [:] }; candidate.draftText?[id.uuidString] = draft }
            if !t.draftPhotos.isEmpty {
                if candidate.draftPhotos == nil { candidate.draftPhotos = [:] }
                candidate.draftPhotos?[id.uuidString] = try t.draftPhotos.map { try blob($0, .draftPhoto) }
            }
            if let u = try upload(t.draftUpload, .draftFile) {
                if candidate.draftUploads == nil { candidate.draftUploads = [:] }; candidate.draftUploads?[id.uuidString] = u
            }
        }
        let writes = try blobs.map { b -> Blob in
            guard let ref = attachments[b.ref] else { throw BackupFailure.invalidArchive }; return Blob(ref: ref, bytes: b.bytes)
        }
        return BackupRestore(original: original, candidate: candidate, writes: writes)
    }
}

struct BackupRestore {
    let original, candidate: Library
    fileprivate let writes: [BackupScope.Blob]

    /// The app's library has a single main-actor writer. Add only new, exclusively created
    /// sidecars; the sole publication point is ShelfDisk.save's atomic manifest replacement.
    /// A process killed before publication may leave unreachable protected sidecars, never
    /// a manifest pointing at a partially written attachment. No recovery copies are pruned.
    @MainActor func commit(to disk: ShelfDisk, authorize: () throws -> Void) throws {
        try commit(to: disk, authorize: authorize, beforePublication: {})
    }
    @MainActor func commit(to disk: ShelfDisk, authorize: () throws -> Void, beforePublication: () throws -> Void) throws {
        try authorize()
        guard try disk.read() == original else { throw BackupFailure.staleReview }
        // Don't decode/re-encode away fields a newer producer wrote under the same version.
        if FileManager.default.fileExists(atPath: disk.file.path) {
            let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: disk.file)) as? NSDictionary
            let expected = try JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? NSDictionary
            guard let raw, let expected, raw.isEqual(expected) else { throw BackupFailure.staleReview }
        }
        let fm = FileManager.default
        try fm.createDirectory(at: disk.folder, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        var dir = disk.folder, attributes = URLResourceValues(); attributes.isExcludedFromBackup = true; try dir.setResourceValues(attributes)
        let stage = dir.appendingPathComponent("RestoreStage-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.protectionKey: FileProtectionType.complete])
        defer { try? fm.removeItem(at: stage) }
        var linked = [URL]()
        do {
            for b in writes {
                let tmp = stage.appendingPathComponent(b.ref.filename), target = dir.appendingPathComponent(b.ref.filename)
                try b.bytes.write(to: tmp, options: [.withoutOverwriting, .completeFileProtection])
                guard try Data(contentsOf: tmp) == b.bytes else { throw BackupFailure.invalidArchive }
                // linkItem fails on an existing target; no replace-on-rename race.
                try fm.linkItem(at: tmp, to: target); linked.append(target)
            }
            guard try disk.read() == original else { throw BackupFailure.staleReview }
            try beforePublication()
            try authorize()
            try disk.save(candidate) // No subsequent throwing operations.
        } catch {
            for url in linked { try? fm.removeItem(at: url) }
            throw error
        }
    }
}
