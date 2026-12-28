import CoreImage
import UIKit

/// The attachment order and the conversation must still match when encoding finishes.
@MainActor struct PhotoMarkupTarget: Identifiable {
    let id = UUID()
    let source: Data
    private let index: Int
    private let draft: ChatPhotoImportTarget

    init(studio: Studio, index: Int) throws {
        draft = try ChatPhotoImportTarget(studio: studio)
        guard studio.pendingPhotoImports.isEmpty, studio.draftPhotos.indices.contains(index) else {
            throw LocalFailure("Wait for the photos to finish loading.")
        }
        self.index = index
        source = studio.draftPhotos[index]
    }

    func apply(_ jpeg: Data, to studio: Studio) throws {
        try Task.checkCancellation()
        guard studio.pendingPhotoImports == [id], try ChatPhotoImportTarget(studio: studio) == draft else {
            throw LocalFailure("The draft changed. Reopen the photo to edit it.")
        }
        guard jpeg.starts(with: [0xff, 0xd8]), jpeg.count <= ImagePrompt.maxBytes else {
            throw ImageStudioError.invalidImage
        }
        studio.shieldApproval = nil
        studio.draftPhotos[index] = jpeg
    }
}

/// Positions use the top-left origin of the visible image after all preceding
/// edits. Undo replays these small instructions instead of retaining full bitmaps.
struct PhotoMarkupEdit: Sendable {
    enum Tool: String, CaseIterable, Sendable {
        case crop = "Crop", draw = "Draw", arrow = "Arrow", blur = "Blur", cover = "Cover", text = "Text"
        var usesInk: Bool { self == .draw || self == .arrow || self == .text }
    }

    enum InkColor: String, CaseIterable, Sendable {
        case red = "Red", yellow = "Yellow", blue = "Blue", white = "White"
        var color: UIColor {
            switch self {
            case .red: return UIColor(red: 1, green: 0.22, blue: 0.18, alpha: 1)
            case .yellow: return UIColor(red: 1, green: 0.84, blue: 0, alpha: 1)
            case .blue: return UIColor(red: 0.13, green: 0.72, blue: 1, alpha: 1)
            case .white: return .white
            }
        }
    }

    let tool: Tool
    let points: [CGPoint]
    var ink: InkColor = .red
    var text = ""

    static func normalize(_ point: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: min(1, max(0, point.x / max(1, size.width))),
                y: min(1, max(0, point.y / max(1, size.height))))
    }

    private func position(_ point: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: point.x * size.width, y: point.y * size.height)
    }

    func region(in size: CGSize) -> CGRect {
        guard let first = points.first, let last = points.last else { return .zero }
        let a = position(first, in: size), b = position(last, in: size)
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    func lineWidth(in size: CGSize) -> CGFloat { max(1, max(size.width, size.height) * 0.009) }

    func line(in size: CGSize) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first, let last = points.last else { return path }
        let a = position(first, in: size), b = position(last, in: size)
        path.move(to: a)
        if tool == .arrow {
            path.addLine(to: b)
            let angle = atan2(b.y - a.y, b.x - a.x)
            let length = min(hypot(b.y - a.y, b.x - a.x) * 0.45, 5 * lineWidth(in: size))
            for delta: CGFloat in [-0.55, 0.55] {
                path.move(to: b)
                path.addLine(to: CGPoint(x: b.x - length * cos(angle + delta), y: b.y - length * sin(angle + delta)))
            }
        } else {
            for point in points.dropFirst() { path.addLine(to: position(point, in: size)) }
        }
        return path
    }

    private static let context = CIContext(options: [.cacheIntermediates: false])

    private func render(on image: CGImage) throws -> CGImage {
        guard let first = points.first else { throw ImageStudioError.invalidImage }
        let size = CGSize(width: image.width, height: image.height)
        let bounds = CGRect(origin: .zero, size: size)
        let box = region(in: size).integral.intersection(bounds)
        if !tool.usesInk && (box.width < 2 || box.height < 2) {
            throw LocalFailure("Drag a larger rectangle on the photo.")
        }
        if tool == .crop {
            guard let cropped = image.cropping(to: box) else { throw ImageStudioError.invalidImage }
            return cropped
        }
        var blurred: CGImage?
        if tool == .blur {
            guard let area = image.cropping(to: box) else { throw ImageStudioError.invalidImage }
            let input = CIImage(cgImage: area)
            let filtered = input.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [
                kCIInputRadiusKey: max(5, max(size.width, size.height) * 0.025)
            ])
            guard let result = Self.context.createCGImage(filtered, from: input.extent) else {
                throw LocalFailure("Could not blur this area. Try Cover instead.")
            }
            blurred = result
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let result = UIGraphicsImageRenderer(size: size, format: format).image { canvas in
            UIImage(cgImage: image).draw(in: bounds)
            let cg = canvas.cgContext
            switch tool {
            case .draw, .arrow:
                cg.setStrokeColor(ink.color.cgColor)
                cg.setLineWidth(lineWidth(in: size))
                cg.setLineCap(.round)
                cg.setLineJoin(.round)
                cg.addPath(line(in: size))
                cg.strokePath()
            case .text:
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: UIFont.boldSystemFont(ofSize: max(4, min(size.width, size.height) * 0.065)),
                    .foregroundColor: ink.color, .backgroundColor: UIColor.black
                ]
                let label = text as NSString
                let options: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
                let extent = label.boundingRect(with: size, options: options, attributes: attributes, context: nil).integral.size
                let point = position(first, in: size)
                let origin = CGPoint(x: max(0, min(point.x, size.width - extent.width)),
                                     y: max(0, min(point.y, size.height - extent.height)))
                label.draw(with: CGRect(origin: origin, size: extent), options: options, attributes: attributes, context: nil)
            case .cover:
                cg.setFillColor(UIColor.black.cgColor)
                cg.fill(box)
            case .blur:
                if let blurred { UIImage(cgImage: blurred).draw(in: box) }
            case .crop: break
            }
        }
        guard let output = result.cgImage else { throw ImageStudioError.invalidImage }
        return output
    }

    static func render(_ edits: [Self], on source: CGImage) async throws -> CGImage {
        var image = source
        for edit in edits {
            try Task.checkCancellation()
            image = try autoreleasepool { try edit.render(on: image) }
        }
        return image
    }

    static func load(_ data: Data) async throws -> CGImage {
        try ImageStudioMedia.raster(data, maxSide: ImagePrompt.maxSide)
    }

    static func encode(_ image: CGImage) async throws -> Data {
        guard let png = UIImage(cgImage: image).pngData() else { throw ImageStudioError.invalidImage }
        return try ImagePrompt.prepare(png)
    }
}
