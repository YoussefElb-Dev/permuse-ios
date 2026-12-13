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
    static func standard() -> ShelfDisk {
        let dir = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        return ShelfDisk(folder:dir.appendingPathComponent("Permuse",isDirectory:true))
    }
    var file: URL { folder.appendingPathComponent("Library-v1.json") }
    func read() throws -> Library {
        do {
            let data = try Data(contentsOf:file); var lib = try JSONDecoder().decode(Library.self,from:data)
            guard lib.version == 1 else { throw CocoaError(.coderReadCorrupt) }; lib.recover(); return lib
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile { return Library() }
    }
    func save(_ lib: Library) throws {
        let fm = FileManager.default; try fm.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.protectionKey:FileProtectionType.complete])
        var dir = folder; var vals = URLResourceValues(); vals.isExcludedFromBackup = true; try dir.setResourceValues(vals)
        let data = try JSONEncoder().encode(lib); try data.write(to:file,options:[.atomic,.completeFileProtection])
    }
}

extension ShelfDisk {
    func storeImage(_ data: Data) throws -> UUID {
        let id = UUID(); try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        try data.write(to:folder.appendingPathComponent(id.uuidString + ".jpg"),options:[.atomic,.completeFileProtection]); return id
    }
    func image(_ id: UUID) throws -> Data { try Data(contentsOf:folder.appendingPathComponent(id.uuidString + ".jpg")) }
    func uploadURL(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".upload") }
    func storeUpload(_ file:UploadContent) throws -> StoredUpload {
        let ref = StoredUpload(id:UUID(),name:file.name,mime:file.mime)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.protectionKey:FileProtectionType.complete]); try file.data.write(to:uploadURL(ref.id),options:[.atomic,.completeFileProtection]); return ref
    }
    func upload(_ ref: StoredUpload) throws -> UploadContent { .init(name:ref.name,mime:ref.mime,data:try Data(contentsOf:uploadURL(ref.id),options:.mappedIfSafe)) }
    func pruneImages(for library: Library) {
        let keep = Set(library.threads.flatMap { $0.messages.compactMap(\.imageID) + $0.messages.compactMap { $0.upload?.id } })
        for url in (try? FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil)) ?? [] where ["jpg","upload"].contains(url.pathExtension) {
            if let id = UUID(uuidString:url.deletingPathExtension().lastPathComponent), !keep.contains(id) { try? FileManager.default.removeItem(at:url) }
        }
    }
}
