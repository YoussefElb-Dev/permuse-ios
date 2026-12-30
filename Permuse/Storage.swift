import Foundation
import Security

protocol TokenVault {
    func get(_ id: UUID) throws -> String
    func set(_ value: String, for id: UUID) throws
    func remove(_ id: UUID) throws
}
struct KeychainVault: TokenVault {
    let service: String
    init(service: String = (Bundle.main.bundleIdentifier ?? "app.permuse.iphone") + ".provider") { self.service = service }
    private func query(_ id: UUID) -> [String:Any] {
        [kSecClass as String:kSecClassGenericPassword, kSecAttrService as String:service, kSecAttrAccount as String:id.uuidString,
         kSecAttrSynchronizable as String:false]
    }
    private func check(_ status: OSStatus) throws { guard status == errSecSuccess else { throw VaultError(status:status) } }
    func get(_ id: UUID) throws -> String {
        var q = query(id); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?; let status = SecItemCopyMatching(q as CFDictionary,&result)
        if status == errSecItemNotFound { return "" }; try check(status)
        guard let data = result as? Data, let key = String(data:data,encoding:.utf8) else { throw VaultError(status:errSecDecode) }; return key
    }
    func set(_ value: String, for id: UUID) throws {
        if value.isEmpty { try remove(id); return }
        let q = query(id); let attrs: [String:Any] = [kSecValueData as String:Data(value.utf8), kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let status = SecItemUpdate(q as CFDictionary,attrs as CFDictionary)
        if status == errSecItemNotFound { try check(SecItemAdd(q.merging(attrs) { _, new in new } as CFDictionary,nil)) } else { try check(status) }
    }
    func remove(_ id: UUID) throws {
        let status = SecItemDelete(query(id) as CFDictionary); if status != errSecItemNotFound { try check(status) }
    }
    struct VaultError: LocalizedError { var status: OSStatus; var errorDescription: String? { "Keychain is unavailable (\(status)). Unlock this device and try again." } }
}

struct ShelfDisk {
    let folder: URL

    enum CorruptLibrary: LocalizedError {
        case decoding
        case unsupportedVersion(Int)

        var errorDescription: String? {
            switch self {
            case .decoding: return "The saved library cannot be decoded."
            case .unsupportedVersion(let version): return "The saved library uses unsupported version \(version)."
            }
        }
    }

    enum PreservationError: LocalizedError {
        case libraryIsReadable
        case sourceChanged
        case copyMismatch

        var errorDescription: String? {
            switch self {
            case .libraryIsReadable: return "The saved library is readable and does not need recovery."
            case .sourceChanged: return "The saved library changed during recovery. No copy was kept."
            case .copyMismatch: return "The recovery copy did not match the saved library."
            }
        }
    }

    static func standard() -> ShelfDisk {
        let dir = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        return ShelfDisk(folder:dir.appendingPathComponent("Permuse",isDirectory:true))
    }
    var file: URL { folder.appendingPathComponent("Library-v1.json") }
    func read() throws -> Library {
        let data: Data
        do {
            data = try Data(contentsOf:file)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile { return Library() }
        var library = try decode(data)
        library.recover()
        return library
    }
    func preserveCorruptFile() throws -> URL {
        let fm = FileManager.default
        let original = try Data(contentsOf:file)
        do {
            _ = try decode(original)
            throw PreservationError.libraryIsReadable
        } catch is CorruptLibrary { }

        let recoveryFolder = folder.appendingPathComponent("Recovery",isDirectory:true)
        try fm.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.protectionKey:FileProtectionType.complete])
        try fm.setAttributes([.protectionKey:FileProtectionType.complete],ofItemAtPath:folder.path)
        try excludeFromBackup(folder)
        try fm.createDirectory(at:recoveryFolder,withIntermediateDirectories:true,attributes:[.protectionKey:FileProtectionType.complete])
        try fm.setAttributes([.protectionKey:FileProtectionType.complete],ofItemAtPath:recoveryFolder.path)
        try excludeFromBackup(recoveryFolder)

        let copy = recoveryFolder.appendingPathComponent("Library-v1-\(UUID().uuidString).json")
        var created = false
        do {
            // Atomic writing avoids leaving a partial copy after interruption.
            try original.write(to:copy,options:[.atomic,.completeFileProtection])
            created = true
            try fm.setAttributes([.protectionKey:FileProtectionType.complete],ofItemAtPath:copy.path)
            try excludeFromBackup(copy)

            let copiedData = try Data(contentsOf:copy)
            guard copiedData == original else { throw PreservationError.copyMismatch }
            do {
                _ = try decode(copiedData)
                throw PreservationError.copyMismatch
            } catch is CorruptLibrary { }

            let currentData = try Data(contentsOf:file)
            guard currentData == original else { throw PreservationError.sourceChanged }
            do {
                _ = try decode(currentData)
                throw PreservationError.sourceChanged
            } catch is CorruptLibrary { }
            return copy
        } catch {
            if created { try? fm.removeItem(at:copy) }
            throw error
        }
    }
    func save(_ lib: Library) throws {
        let fm = FileManager.default; try fm.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.protectionKey:FileProtectionType.complete])
        var dir = folder; var vals = URLResourceValues(); vals.isExcludedFromBackup = true; try dir.setResourceValues(vals)
        let data = try JSONEncoder().encode(lib); try data.write(to:file,options:[.atomic,.completeFileProtection])
    }

    private func decode(_ data: Data) throws -> Library {
        let library: Library
        do { library = try JSONDecoder().decode(Library.self,from:data) }
        catch { throw CorruptLibrary.decoding }
        guard library.version == 1 else { throw CorruptLibrary.unsupportedVersion(library.version) }
        return library
    }

    private func excludeFromBackup(_ url: URL) throws {
        var protectedURL = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try protectedURL.setResourceValues(values)
    }
}

extension ShelfDisk {
    func storeImage(_ data: Data) throws -> UUID {
        let id = UUID(); try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        try data.write(to:folder.appendingPathComponent(id.uuidString + ".jpg"),options:[.atomic,.completeFileProtection]); return id
    }
    func image(_ id: UUID) throws -> Data { try Data(contentsOf:folder.appendingPathComponent(id.uuidString + ".jpg")) }
    func storeDraftImage(_ data: Data) throws -> UUID {
        let id = UUID()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        try data.write(to: folder.appendingPathComponent("draft-\(id.uuidString).jpg"), options: [.atomic, .completeFileProtection])
        return id
    }
    func draftImage(_ id: UUID) throws -> Data { try Data(contentsOf: folder.appendingPathComponent("draft-\(id.uuidString).jpg"), options: .mappedIfSafe) }
    func removeDraftImages(_ ids: [UUID]) { removeUnusedDrafts(Set(ids.map { "draft-" + $0.uuidString + ".jpg" })) }
    func hasDraftImage(_ id: UUID) -> Bool { FileManager.default.fileExists(atPath: folder.appendingPathComponent("draft-\(id.uuidString).jpg").path) }
    func uploadURL(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".upload") }
    func storeUpload(_ file:UploadContent) throws -> StoredUpload {
        let ref = StoredUpload(id:UUID(),name:file.name,mime:file.imageMIME ?? file.mime)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.protectionKey:FileProtectionType.complete]); try file.data.write(to:uploadURL(ref.id),options:[.atomic,.completeFileProtection]); return ref
    }
    func upload(_ ref: StoredUpload) throws -> UploadContent { .init(name:ref.name,mime:ref.mime,data:try Data(contentsOf:uploadURL(ref.id),options:.mappedIfSafe)) }
    func storeDraftUpload(_ file: UploadContent) throws -> StoredUpload {
        let ref = StoredUpload(id: UUID(), name: file.name, mime: file.mime)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        try file.data.write(to: folder.appendingPathComponent("draft-\(ref.id.uuidString).upload"), options: [.atomic, .completeFileProtection])
        return ref
    }
    func draftUpload(_ ref: StoredUpload) throws -> UploadContent { .init(name: ref.name, mime: ref.mime, data: try Data(contentsOf: folder.appendingPathComponent("draft-\(ref.id.uuidString).upload"), options: .mappedIfSafe)) }
    func removeDraftUpload(_ ref: StoredUpload?) { if let ref { removeUnusedDrafts(["draft-" + ref.id.uuidString + ".upload"]) } }
    func hasDraftUpload(_ ref: StoredUpload) -> Bool { FileManager.default.fileExists(atPath: folder.appendingPathComponent("draft-\(ref.id.uuidString).upload").path) }
    // Limit ordinary draft cleanup to the requested files, and always recheck the
    // persisted manifest. A draft may now belong to an archive or trash record.
    private func removeUnusedDrafts(_ names: Set<String>) {
        guard !names.isEmpty, cleanupAllowed, let saved = try? read() else { return }
        for name in names.subtracting(saved.allConversationFiles) {
            try? removeRegularFile(name)
        }
    }

    func pruneImages(for library: Library) {
        guard cleanupAllowed, let saved = try? read(), saved == library,
              let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return }
        let keep = saved.allConversationFiles
        for name in names where !keep.contains(name) {
            let url = folder.appendingPathComponent(name)
            guard ["jpg", "upload"].contains(url.pathExtension),
                  let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                  name == id.uuidString + "." + url.pathExtension else { continue }
            try? removeRegularFile(name)
        }
    }

    // Recovery copies can be undecodable. Their sidecar references cannot be
    // enumerated reliably, so never infer that any of those files are disposable.
    private var cleanupAllowed: Bool {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return false }
        return !names.contains("Recovery") && names.contains(file.lastPathComponent)
    }

    private func regularSize(_ name: String) throws -> Int64 {
        let url = folder.appendingPathComponent(name)
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .linkCountKey])
        guard values.isRegularFile == true, values.isSymbolicLink == false,
              values.linkCount == 1, let bytes = values.fileSize else { throw LifecycleFailure.conflict }
        return Int64(bytes)
    }

    private func removeRegularFile(_ name: String) throws {
        _ = try regularSize(name)
        try FileManager.default.removeItem(at: folder.appendingPathComponent(name))
    }

    func storageReport(_ library: Library, protected: Set<UUID>) -> ConversationStorageReport {
        func included(_ chat: ChatThread) -> Bool { chat.project.map { !protected.contains($0) } ?? true }
        var visible = library.activeFiles(including: included)
        var keep = library.retainedActiveFiles
        var trash = Set<String>()
        for item in library.shelved ?? [] {
            let files = item.conversationFiles
            if included(item.thread) { visible.formUnion(files) }
            if included(item.thread) && item.shelf == .trash { trash.formUnion(files) }
            else { keep.formUnion(files) }
        }
        let safe = cleanupAllowed && (try? read()) == library
        let reclaim = safe ? trash.subtracting(keep) : []
        var result = ConversationStorageReport(cleanupAvailable: safe)
        for name in visible {
            guard let bytes = try? regularSize(name) else { result.unavailable += 1; continue }
            result.logicalBytes += bytes
            if name.hasPrefix("draft-") { result.draftBytes += bytes }
            else if name.hasSuffix(".jpg") { result.photoBytes += bytes }
            else { result.uploadBytes += bytes }
            if reclaim.contains(name) { result.reclaimableBytes += bytes }
        }
        return result
    }

    func reclaimableBytes(for item: ShelvedConversation, in library: Library) -> Int64 {
        guard cleanupAllowed, item.shelf == .trash, (try? read()) == library,
              library.shelved?.contains(item) == true else { return 0 }
        var candidate = library
        do { try candidate.purgeConversation(item.id) } catch { return 0 }
        return item.conversationFiles.subtracting(candidate.allConversationFiles).reduce(Int64(0)) {
            $0 + ((try? regularSize($1)) ?? 0)
        }
    }

    // Called only after atomic publication, never sweep unrelated orphan files.
    func removePurgedFiles(_ item: ShelvedConversation, keeping library: Library) throws {
        let removed = item.conversationFiles.subtracting(library.allConversationFiles)
        guard !removed.isEmpty else { return }
        guard item.shelf == .trash, cleanupAllowed, try read() == library else { throw LifecycleFailure.conflict }
        for name in removed { try removeRegularFile(name) }
    }
}

struct ConversationStorageReport {
    let cleanupAvailable: Bool
    var logicalBytes: Int64 = 0, reclaimableBytes: Int64 = 0
    var photoBytes: Int64 = 0, uploadBytes: Int64 = 0, draftBytes: Int64 = 0
    var unavailable = 0
}

private extension ChatThread {
    var messageFiles: Set<String> {
        var files = Set<String>()
        for entry in messages {
            for id in entry.photoIDs { files.insert(id.uuidString + ".jpg") }
            if let upload = entry.upload { files.insert(upload.id.uuidString + ".upload") }
        }
        return files
    }
}

private extension ShelvedConversation {
    var conversationFiles: Set<String> {
        var files = thread.messageFiles
        for id in photos ?? [] { files.insert("draft-" + id.uuidString + ".jpg") }
        if let upload { files.insert("draft-" + upload.id.uuidString + ".upload") }
        return files
    }
}

private extension Library {
    func activeFiles(including include: (ChatThread) -> Bool) -> Set<String> {
        var files = Set<String>()
        var keys: Set<String> = ["new"]
        for chat in threads where include(chat) {
            files.formUnion(chat.messageFiles); keys.insert(chat.id.uuidString)
        }
        for key in keys {
            for id in draftPhotos?[key] ?? [] { files.insert("draft-" + id.uuidString + ".jpg") }
            if let upload = draftUploads?[key] { files.insert("draft-" + upload.id.uuidString + ".upload") }
        }
        return files
    }

    var allConversationFiles: Set<String> {
        var files = retainedActiveFiles
        for item in shelved ?? [] { files.formUnion(item.conversationFiles) }
        return files
    }

    var retainedActiveFiles: Set<String> {
        var files = activeFiles(including: { _ in true })
        // Even unmatched draft keys are owned. Do not include them in visible totals.
        for ids in (draftPhotos ?? [:]).values {
            for id in ids { files.insert("draft-" + id.uuidString + ".jpg") }
        }
        for upload in (draftUploads ?? [:]).values { files.insert("draft-" + upload.id.uuidString + ".upload") }
        return files
    }
}
