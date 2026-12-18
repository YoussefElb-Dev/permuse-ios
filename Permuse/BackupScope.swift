import Foundation

/// Independent v1 DTOs: adding a setting or a secret to Library cannot extend the archive.
struct BackupScope: Codable {
    struct Project: Codable { let name, instructions: String; let protected: Bool }
    struct Message: Codable {
        let id: UUID; let role: Role; let text: String; let state: EntryState
        let photos: [UUID]; let upload: StoredUpload?; let model: String?
    }
    struct Thread: Codable {
        let id: UUID; let title, model: String; let updated: Date
        let instructions: String?; let parent, fork: UUID?; let revision: Bool?
        let messages: [Message]; let draft: String?; let draftPhotos: [UUID]; let draftUpload: StoredUpload?
    }
    enum Kind: String, Codable { case photo, file, draftPhoto, draftFile }
    struct Ref: Codable, Hashable {
        let kind: Kind; let id: UUID
        var filename: String {
            switch kind {
            case .photo: return id.uuidString + ".jpg"
            case .file: return id.uuidString + ".upload"
            case .draftPhoto: return "draft-" + id.uuidString + ".jpg"
            case .draftFile: return "draft-" + id.uuidString + ".upload"
            }
        }
    }
    struct Blob: Codable { let ref: Ref; let bytes: Data }
    let version: Int, project: Project?, threads: [Thread], blobs: [Blob]
    static let exclusions = "Only saved chats, their text and attachment drafts, and referenced photos/files in the selected workspace. No credentials, providers, bookmarks, private notes, temporary chats, unsent queue, unassigned composer, project files, clips, usage, per-answer attempt metadata, or other settings. Lost passphrases cannot be recovered."

    static func open(_ file: Data, passphrase: String) throws -> Self {
        let scope = try JSONDecoder().decode(Self.self, from: BackupEnvelope.open(file, passphrase: passphrase))
        try scope.validate(); return scope
    }

    static func capture(_ library: Library, project id: UUID?, privacy: ProjectPrivacy, unlocked: Set<UUID>, disk: ShelfDisk) throws -> Self {
        guard privacy.allows(id, unlockedProjects: unlocked) else { throw BackupFailure.unavailable }
        var project: Project?
        if let id {
            guard let desk = library.workbench?.desks.first(where: { $0.id == id }) else { throw BackupFailure.unavailable }
            project = Project(name: desk.name, instructions: desk.instructions, protected: privacy.protectedProjects.contains(id))
        }
        let chosen = library.threads.filter { $0.project == id }
        guard chosen.count <= 1000, chosen.reduce(0, { $0 + $1.messages.count }) <= 20_000 else { throw BackupFailure.tooLarge }
        let selected = Set(chosen.map(\.id))
        let records = try chosen.map { t -> Thread in
            // Never expand scope to repair a dangling parent link or silently discard it.
            if let parent = t.parent, !selected.contains(parent) { throw BackupFailure.invalidArchive }
            let key = t.id.uuidString
            return Thread(id: t.id, title: t.title, model: t.route.model, updated: t.updated,
                          instructions: t.instructions, parent: t.parent, fork: t.forkEntry, revision: t.isRevision,
                          messages: t.messages.map { Message(id: $0.id, role: $0.role, text: $0.text, state: $0.state,
                                                             photos: $0.photoIDs, upload: $0.upload, model: $0.model) },
                          draft: library.draftText?[key] ?? t.sharedText, draftPhotos: library.draftPhotos?[key] ?? [],
                          draftUpload: library.draftUploads?[key])
        }
        var left = 20 * 1024 * 1024, blobs = [Blob]()
        let refs = references(records)
        guard refs.count <= 2048 else { throw BackupFailure.tooLarge }
        for ref in refs.sorted(by: { $0.filename < $1.filename }) {
            let bytes = try boundedFile(disk.folder.appendingPathComponent(ref.filename), maximum: min(left, 12 * 1024 * 1024))
            left -= bytes.count; blobs.append(Blob(ref: ref, bytes: bytes))
        }
        let scope = Self(version: 1, project: project, threads: records, blobs: blobs)
        try scope.validate()
        guard try JSONEncoder().encode(scope).count <= BackupEnvelope.maxPayload else { throw BackupFailure.tooLarge }
        return scope
    }

    static func boundedFile(_ url: URL, maximum: Int) throws -> Data {
        let attributes = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard attributes.isRegularFile == true, attributes.isSymbolicLink != true, let size = attributes.fileSize,
              (0...maximum).contains(size) else { throw BackupFailure.tooLarge }
        let handle = try FileHandle(forReadingFrom: url); defer { try? handle.close() }
        let bytes = try handle.read(upToCount: size + 1) ?? Data()
        guard bytes.count == size else { throw BackupFailure.invalidArchive }; return bytes
    }

    private static func references(_ threads: [Thread]) -> Set<Ref> {
        var refs = Set<Ref>()
        for t in threads {
            for m in t.messages {
                for id in m.photos { refs.insert(Ref(kind: .photo, id: id)) }
                if let u = m.upload { refs.insert(Ref(kind: .file, id: u.id)) }
            }
            for id in t.draftPhotos { refs.insert(Ref(kind: .draftPhoto, id: id)) }
            if let u = t.draftUpload { refs.insert(Ref(kind: .draftFile, id: u.id)) }
        }; return refs
    }

    func validate() throws {
        guard version == 1, threads.count <= 1000, blobs.count <= 2048,
              threads.reduce(0, { $0 + $1.messages.count }) <= 20_000,
              Set(threads.map(\.id)).count == threads.count,
              Set(blobs.map(\.ref)).count == blobs.count,
              Self.references(threads) == Set(blobs.map(\.ref)),
              blobs.allSatisfy({ !$0.bytes.isEmpty && $0.bytes.count <= 12 * 1024 * 1024 }),
              blobs.reduce(0, { $0 + $1.bytes.count }) <= 20 * 1024 * 1024 else { throw BackupFailure.invalidArchive }
        let index = Dictionary(uniqueKeysWithValues: threads.map { ($0.id, $0) })
        func safe(_ upload: StoredUpload?) -> Bool {
            guard let upload else { return true }
            return !upload.name.isEmpty && upload.name.utf8.count <= 255 && ![".", ".."].contains(upload.name)
                && !upload.name.contains("/") && !upload.name.contains("\\")
                && upload.name.rangeOfCharacter(from: .controlCharacters) == nil && upload.mime.utf8.count <= 255
        }
        for t in threads {
            guard Set(t.messages.map(\.id)).count == t.messages.count, safe(t.draftUpload),
                  (t.draft?.utf8.count ?? 0) <= 100_000, t.draftPhotos.count <= 16,
                  t.messages.allSatisfy({ $0.state != .writing && safe($0.upload) && $0.photos.count <= 16 })
            else { throw BackupFailure.invalidArchive }
            if let parent = t.parent {
                guard let fork = t.fork, index[parent]?.messages.contains(where: { $0.id == fork }) == true else { throw BackupFailure.invalidArchive }
                var seen: Set<UUID> = [t.id], cursor: UUID? = parent
                while let next = cursor {
                    guard seen.insert(next).inserted, seen.count <= 128 else { throw BackupFailure.invalidArchive }; cursor = index[next]?.parent
                }
            } else if t.fork != nil { throw BackupFailure.invalidArchive }
        }
    }
}
