import Foundation
import ImageIO

struct ImageStudioItem: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let date: Date
    let providerID: UUID
    let providerName: String
    let recipe: ImageStudioRecipe
    let wasEdit: Bool
    var parentID: UUID? = nil
    var actionName: String { wasEdit ? "Edit" : (parentID == nil ? "Generation" : "Variation") }
}

@globalActor actor ImageStudioIO { static let shared = ImageStudioIO() }

/// Each directory is an independent, atomically published gallery entry. The chat
/// library and its attachment pruning never own any of these files.
struct ImageStudioGallery: Sendable {
    static let writeOptions: Data.WritingOptions = [.atomic, .completeFileProtection]
    let directory: URL
    init(libraryFolder: URL) {
        directory = libraryFolder.appendingPathComponent("ImageStudio-v1", isDirectory: true)
    }
    private func folder(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString, isDirectory: true) }
    func shareURL(for id: UUID) -> URL { folder(id).appendingPathComponent("Image.png") }

    @ImageStudioIO func items() throws -> [ImageStudioItem] {
        let urls: [URL]
        do { urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]) }
        catch let e as CocoaError where e.code == .fileReadNoSuchFile || e.code == .fileNoSuchFile { return [] }
        return try urls.compactMap { url -> ImageStudioItem? in
            guard let id = UUID(uuidString: url.lastPathComponent) else { return nil }
            let info = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard info.isDirectory == true, info.isSymbolicLink != true else { throw ImageStudioError.unavailable }
            let data = try ImageStudioMedia.read(url.appendingPathComponent("details.json"), limit: 256 * 1024)
            let item = try JSONDecoder().decode(ImageStudioItem.self, from: data)
            guard item.id == id else { throw ImageStudioError.unavailable }
            return item
        }.sorted { $0.date > $1.date }
    }

    @ImageStudioIO func checkCapacity() throws {
        guard try items().count < 80 else { throw ImageStudioError.galleryFull }
    }

    @ImageStudioIO func save(_ input: Data, recipe: ImageStudioRecipe, providerID: UUID,
                             providerName: String, wasEdit: Bool, parentID: UUID? = nil) throws -> ImageStudioItem {
        try recipe.validate()
        guard input.count <= ImageStudioWire.maxImageBytes else { throw ImageStudioError.tooLarge }
        let existing = try items()
        guard existing.count < 80 else { throw ImageStudioError.galleryFull }
        let image = try ImageStudioMedia.png(input, maxSide: 3072)
        let thumb = try ImageStudioMedia.png(image, maxSide: 240)
        var remaining = 256 * 1024 * 1024 - image.count
        for item in existing {
            let size = try shareURL(for: item.id).resourceValues(forKeys: [.fileSizeKey]).fileSize
            guard let size, size >= 0, size <= remaining else { throw ImageStudioError.galleryFull }
            remaining -= size
        }
        let item = ImageStudioItem(id: UUID(), date: Date(), providerID: providerID, providerName: providerName, recipe: recipe, wasEdit: wasEdit, parentID: parentID)
        let fm = FileManager.default
        let attributes: [FileAttributeKey: Any] = [.protectionKey: FileProtectionType.complete]
        var root = directory
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: attributes)
        var values = URLResourceValues(); values.isExcludedFromBackup = true; try root.setResourceValues(values)
        let staging = root.appendingPathComponent(".pending-" + item.id.uuidString, isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: attributes)
        defer { try? fm.removeItem(at: staging) }
        for (name, data) in [("Image.png", image), ("thumbnail.png", thumb), ("details.json", try JSONEncoder().encode(item))] {
            try Task.checkCancellation()
            try data.write(to: staging.appendingPathComponent(name), options: Self.writeOptions)
        }
        try Task.checkCancellation()
        try fm.moveItem(at: staging, to: folder(item.id))
        return item
    }

    @ImageStudioIO func preview(_ id: UUID, thumbnail: Bool) throws -> CGImage {
        let url = thumbnail ? folder(id).appendingPathComponent("thumbnail.png") : shareURL(for: id)
        return try ImageStudioMedia.raster(ImageStudioMedia.read(url, limit: thumbnail ? 512 * 1024 : ImageStudioWire.maxImageBytes), maxSide: thumbnail ? 240 : 1600)
    }

    @ImageStudioIO func editPNG(_ id: UUID) throws -> Data {
        try ImageStudioMedia.png(ImageStudioMedia.read(shareURL(for: id), limit: ImageStudioWire.maxImageBytes), maxSide: 2048)
    }

    @ImageStudioIO func chatJPEG(_ id: UUID) throws -> Data {
        // Validate and rasterize before using the same JPEG budget as the chat composer.
        try ImagePrompt.prepare(editPNG(id))
    }

    @ImageStudioIO func remove(_ id: UUID) throws { try FileManager.default.removeItem(at: folder(id)) }
}
