import CoreTransferable
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum ImageStudioMedia {
    static let photoLimit = 32 * 1024 * 1024

    // A Transferable file may live in another process and need not fit in memory.
    // Bound the actual read as well as the advertised file size.
    static func read(_ url: URL, limit: Int) throws -> Data {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize,
              size >= 0, size <= limit else { throw ImageStudioError.tooLarge }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var data = Data()
        while let chunk = try file.read(upToCount: min(128 * 1024, limit - data.count + 1)), !chunk.isEmpty {
            try Task.checkCancellation()
            guard chunk.count <= limit - data.count else { throw ImageStudioError.tooLarge }
            data.append(chunk)
        }
        return data
    }

    static func validPixelSize(width: Int, height: Int) -> Bool {
        width > 0 && height > 0 && width <= 16_384 && height <= 16_384 && width <= 50_000_000 / height
    }

    /// Read dimensions before decoding. Rasterizing a frame with its orientation
    /// applied keeps EXIF, GPS, filenames and other source metadata out of requests/exports.
    static func raster(_ data: Data, maxSide: Int, allowMultiFrame: Bool = false,
                       fallback: ((Data, Int) throws -> CGImage)? = nil) throws -> CGImage {
        try Task.checkCancellation()
        guard !data.isEmpty, data.count <= photoLimit else { throw ImageStudioError.tooLarge }
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let type = CGImageSourceGetType(source),
              let ut = UTType(type as String), ut.conforms(to: .image),
              !ut.conforms(to: .svg), !ut.conforms(to: .pdf) else { throw ImageStudioError.invalidImage }
        let count = CGImageSourceGetCount(source)
        guard allowMultiFrame ? count >= 1 : count == 1,
              CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int, let height = props[kCGImagePropertyPixelHeight] as? Int,
              validPixelSize(width: width, height: height) else { throw ImageStudioError.invalidImage }

        try Task.checkCancellation()
        if let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: max(1, min(maxSide, max(width, height)))
        ] as CFDictionary) { return image }

        // Only ImageIO explicitly selects frame zero. Keep whole-file fallback to validated stills.
        try Task.checkCancellation()
        guard count == 1, let fallback else { throw ImageStudioError.invalidImage }
        return try fallback(data, maxSide)
    }

    static func png(_ input: Data, maxSide: Int) throws -> Data {
        let image = try raster(input, maxSide: maxSide)
        try Task.checkCancellation()
        let output = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(output as CFMutableData, UTType.png.identifier as CFString, 1, nil) else {
            throw ImageStudioError.invalidImage
        }
        CGImageDestinationAddImage(target, image, nil)
        guard CGImageDestinationFinalize(target) else { throw ImageStudioError.invalidImage }
        guard output.length <= ImageStudioWire.maxImageBytes else { throw ImageStudioError.tooLarge }
        return output as Data
    }

    @ImageStudioIO static func editPreview(_ data: Data) throws -> CGImage { try raster(data, maxSide: 320) }
}

struct ImageStudioPhoto: Transferable {
    let png: Data
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            let input = try ImageStudioMedia.read(received.file, limit: ImageStudioMedia.photoLimit)
            return ImageStudioPhoto(png: try ImageStudioMedia.png(input, maxSide: 2048))
        }
        DataRepresentation(importedContentType: .image) { data in
            ImageStudioPhoto(png: try ImageStudioMedia.png(data, maxSide: 2048))
        }
    }
}
