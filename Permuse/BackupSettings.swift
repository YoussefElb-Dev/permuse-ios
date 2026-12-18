import CryptoKit
import Foundation

/// One explicit grant, separate from read-only source folders and the portable Library.
struct BackupSettings: Codable {
    let grant: DriveGrant
    let passphrase: String
    let sync: Bool
    let protected: Bool
    var lastDigest: Data?
    var lastWrite: Date?
    var handled = [String]()

    init(grant: DriveGrant, passphrase: String, sync: Bool, protected: Bool) throws {
        guard passphrase.count >= 12, passphrase.utf8.count <= 1024,
              !passphrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw BackupFailure.invalidPassphrase
        }
        self.grant = grant; self.passphrase = passphrase; self.sync = sync; self.protected = protected
    }

    mutating func remember(_ name: String) {
        handled.removeAll { $0 == name }
        handled.append(name)
        if handled.count > 1024 { handled.removeFirst(handled.count - 1024) }
    }
}

/// Bookmarks can exceed Keychain item limits. Keep only the wrapping key in the
/// non-synchronizing WhenUnlockedThisDeviceOnly vault. A surviving Keychain item
/// without its installation's settings file never enables automatic exports.
struct BackupSettingsStore {
    private static let slot = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1))
    private let vault: any TokenVault
    private let disk: ShelfDisk
    var file: URL { disk.folder.appendingPathComponent("BackupFolder-v1.sealed") }

    init(disk: ShelfDisk, vault: any TokenVault = KeychainVault(service:
        (Bundle.main.bundleIdentifier ?? "app.permuse.iphone") + ".backup-folder")) {
        self.disk = disk; self.vault = vault
    }

    private func key(create: Bool) throws -> SymmetricKey {
        let raw = try vault.get(Self.slot)
        if raw.isEmpty, create {
            let fresh = SymmetricKey(size: .bits256)
            try vault.set(fresh.withUnsafeBytes { Data($0).base64EncodedString() }, for: Self.slot)
            return fresh
        }
        guard let bytes = Data(base64Encoded: raw), bytes.count == 32 else { throw BackupFailure.unavailable }
        return SymmetricKey(data: bytes)
    }

    func load() throws -> BackupSettings? {
        let data: Data
        do { data = try Data(contentsOf: file) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
        let bytes = try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key(create: false))
        return try JSONDecoder().decode(BackupSettings.self, from: bytes)
    }

    func save(_ value: BackupSettings) throws {
        var folder = disk.folder, values = URLResourceValues()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete])
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        let box = try AES.GCM.seal(JSONEncoder().encode(value), using: key(create: true))
        guard let combined = box.combined else { throw BackupFailure.unavailable }
        try combined.write(to: file, options: [.atomic, .completeFileProtection])
    }

    func disable() throws {
        // Remove the opt-in first, even if Keychain is temporarily unavailable.
        do { try FileManager.default.removeItem(at: file) }
        catch let error as CocoaError where error.code == .fileNoSuchFile { }
        try vault.remove(Self.slot)
    }
}
