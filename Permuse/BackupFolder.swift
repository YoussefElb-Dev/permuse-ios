import CryptoKit
import Foundation

/// Files providers may deliver concurrent writes out of order. Publish independent,
/// non-replacing versions; never trust dates, names, or a remote "latest" pointer.
enum BackupFolder {
    struct Snapshot {
        let name: String
        let digest: Data
        let bytes: Data
        fileprivate init(name: String, digest: Data, bytes: Data) {
            self.name = name; self.digest = digest; self.bytes = bytes
        }
    }

    private static let prefix = "Permuse-sync-"
    private static func filename(_ bytes: Data, sync: Bool) -> String {
        let id = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        return (sync ? prefix : "Permuse-backup-") + id + ".pmbak"
    }

    static func prepare(_ scope: BackupScope, passphrase: String, previous: Data?, sync: Bool) throws -> Snapshot? {
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        let plain = try encoder.encode(scope)
        let digest = Data(SHA256.hash(data: plain))
        guard previous != digest else { return nil }
        try Task.checkCancellation()
        let bytes = try BackupEnvelope.seal(plain, passphrase: passphrase)
        return Snapshot(name: filename(bytes, sync: sync), digest: digest, bytes: bytes)
    }

    static func using<T>(_ grant: DriveGrant, perform: (URL) throws -> T) throws -> T {
        try DriveAccess.using(grant) { root in
            try Task.checkCancellation()
            let values = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard root.isFileURL, values.isDirectory == true, values.isSymbolicLink == false else {
                throw BackupFailure.unavailable
            }
            return try perform(root)
        }
    }

    static func write(_ snapshot: Snapshot, root: URL, authorize: () throws -> Void) throws {
        let target = root.appendingPathComponent(snapshot.name)
        var error: NSError?, result: Result<Void, Error>?
        NSFileCoordinator().coordinate(writingItemAt: target, options: [], error: &error) { resolved in
            result = Result {
                guard resolved.standardizedFileURL == target.standardizedFileURL else { throw BackupFailure.unavailable }
                try authorize()
                try snapshot.bytes.write(to: resolved, options: [.withoutOverwriting, .completeFileProtection])
                guard try BackupScope.boundedFile(resolved, maximum: BackupEnvelope.maxFile) == snapshot.bytes else {
                    throw BackupFailure.invalidArchive
                }
            }
        }
        if let error { throw error }
        guard let result else { throw BackupFailure.unavailable }
        try result.get()
    }

    private static func valid(_ name: String) -> Bool {
        guard name.hasPrefix(prefix), name.hasSuffix(".pmbak") else { return false }
        let hash = name.dropFirst(prefix.count).dropLast(6)
        return hash.utf8.count == 64 && hash.allSatisfy { "0123456789abcdef".contains($0) }
    }

    /// Metadata only. Reading even a single archive requires tapping Review.
    static func pending(root: URL, handled: [String]) throws -> [String] {
        let known = Set(handled)
        return try DriveAccess.coordinated(root) { directory in
            let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
            let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
            guard urls.count <= 3000 else { throw BackupFailure.tooLarge }
            var found = [(String, Date)]()
            for url in urls {
                try Task.checkCancellation()
                let name = url.lastPathComponent
                guard valid(name), !known.contains(name), let info = try? url.resourceValues(forKeys: keys),
                      info.isRegularFile == true, info.isSymbolicLink == false,
                      (52...BackupEnvelope.maxFile).contains(info.fileSize ?? 0) else { continue }
                found.append((name, info.contentModificationDate ?? .distantPast))
            }
            return found.sorted { $0.1 > $1.1 }.map { $0.0 }
        }
    }

    static func open(_ name: String, root: URL, passphrase: String) throws -> BackupScope {
        guard valid(name) else { throw BackupFailure.invalidArchive }
        let item = try DriveAccess.descendant(root: root, parts: [name])
        let data = try DriveAccess.coordinated(item) { resolved in
            guard resolved.standardizedFileURL == item.standardizedFileURL else { throw BackupFailure.unavailable }
            return try BackupScope.boundedFile(resolved, maximum: BackupEnvelope.maxFile)
        }
        try Task.checkCancellation()
        guard filename(data, sync: true) == name else { throw BackupFailure.invalidArchive }
        return try BackupScope.open(data, passphrase: passphrase)
    }
}
