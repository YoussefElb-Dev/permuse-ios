import Foundation

enum SharedInbox {
    struct FileEntry: Identifiable, Sendable {
        let id: UUID
        let url: URL
    }

    enum Failure: LocalizedError {
        case unavailable, notAFile, tooLarge

        var errorDescription: String? {
            switch self {
            case .unavailable: return "The shared inbox is unavailable. Check that Permuse and its extension have the same App Group."
            case .notAFile: return "Choose a regular file. Folders and symbolic links can’t be imported."
            case .tooLarge: return "Each shared file must be 32 MB or smaller."
            }
        }
    }

    private static let maxFileBytes = 32_000_000 // Same limit as SourceImport.read.
    private static let protection: [FileAttributeKey: Any] = [.protectionKey: FileProtectionType.complete]

    static var folder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier:"group.app.permuse.iphone")?.appendingPathComponent("Inbox",isDirectory:true)
    }

    private static func prepareFolder() throws -> URL {
        guard var dir = folder else { throw Failure.unavailable }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: protection)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try dir.setResourceValues(values)
        return dir
    }

    static func save(_ text: String) throws {
        guard !text.isEmpty, text.utf8.count <= 100_000 else { throw CocoaError(.fileWriteInapplicableStringEncoding) }
        let dir = try prepareFolder()
        try Data(text.utf8).write(to:dir.appendingPathComponent(UUID().uuidString + ".txt"),options:[.atomic,.completeFileProtection])
    }
    static func pending() -> [URL] {
        guard let folder else { return [] }
        return ((try? FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil)) ?? []).filter { $0.pathExtension == "txt" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private static func safeLeaf(_ value: String?) -> String? {
        guard let value, let leaf = value.replacingOccurrences(of: "\\", with: "/").components(separatedBy: "/").last,
              !leaf.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, leaf != ".", leaf != ".." else { return nil }
        let name = leaf.components(separatedBy: CharacterSet.controlCharacters.union(.newlines)).joined(separator: "_")
        return name.utf8.count <= 255 ? name : nil
    }

    // The provider owns this URL only until its file-representation callback returns.
    static func saveFile(at source: URL, suggestedName: String?) throws {
        guard source.isFileURL else { throw Failure.notAFile }
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let info = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink == false else { throw Failure.notAFile }
        if let size = info.fileSize, size > maxFileBytes { throw Failure.tooLarge }

        var name = safeLeaf(suggestedName) ?? safeLeaf(source.lastPathComponent) ?? "Shared file"
        // Some providers supply a display name without the representation's extension.
        if !name.hasPrefix("."), (name as NSString).pathExtension.isEmpty, !source.pathExtension.isEmpty {
            name = safeLeaf(name + "." + source.pathExtension) ?? name
        }
        let dir = try prepareFolder(), id = UUID().uuidString
        let staging = dir.appendingPathComponent("." + id, isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: protection)
        defer { try? fm.removeItem(at: staging) }

        let destination = staging.appending(component: name, directoryHint: .notDirectory)
        try Data().write(to: destination, options: [.withoutOverwriting, .completeFileProtection])
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        var count = 0
        while let chunk = try input.read(upToCount: 64 * 1024), !chunk.isEmpty {
            guard chunk.count <= maxFileBytes - count else { throw Failure.tooLarge }
            try output.write(contentsOf: chunk)
            count += chunk.count
        }
        if let size = info.fileSize, size != count { throw CocoaError(.fileReadUnknown) }
        try output.close()
        // A scan can see either the complete original or no entry at all.
        try fm.moveItem(at: staging, to: dir.appendingPathComponent(id, isDirectory: true))
    }

    static func pendingFiles() throws -> [FileEntry] {
        guard let folder else { throw Failure.unavailable }
        let fm = FileManager.default
        let dirs: [URL]
        do {
            dirs = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: .skipsHiddenFiles)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile { return [] }

        var entries: [FileEntry] = []
        for dir in dirs {
            guard let id = UUID(uuidString: dir.lastPathComponent) else { continue } // excludes text drafts
            let info = try dir.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard info.isDirectory == true, info.isSymbolicLink == false else { continue }
            let files = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard files.count == 1, let url = files.first else { continue }
            let file = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            if file.isRegularFile == true, file.isSymbolicLink == false { entries.append(FileEntry(id: id, url: url)) }
        }
        return entries.sorted { $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending }
    }

    static func removeFile(_ entry: FileEntry) throws {
        guard let folder else { throw Failure.unavailable }
        try FileManager.default.removeItem(at: folder.appendingPathComponent(entry.id.uuidString, isDirectory: true))
    }
}
