import Foundation

enum SharedInbox {
    static var folder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier:"group.app.permuse.iphone")?.appendingPathComponent("Inbox",isDirectory:true)
    }
    static func save(_ text: String) throws {
        guard let folder else { throw CocoaError(.fileWriteNoPermission) }
        guard !text.isEmpty, text.utf8.count <= 100_000 else { throw CocoaError(.fileWriteInapplicableStringEncoding) }
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.protectionKey:FileProtectionType.complete])
        var dir = folder, values = URLResourceValues(); values.isExcludedFromBackup = true; try dir.setResourceValues(values)
        try Data(text.utf8).write(to:dir.appendingPathComponent(UUID().uuidString + ".txt"),options:[.atomic,.completeFileProtection])
    }
    static func pending() -> [URL] {
        guard let folder else { return [] }
        return ((try? FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil)) ?? []).filter { $0.pathExtension == "txt" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}
