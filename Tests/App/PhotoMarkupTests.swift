import UIKit
import XCTest
@testable import Permuse

@MainActor final class PhotoMarkupTests: XCTestCase {
    private func sample() throws -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: 192, height: 128), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 192, height: 128))
            UIColor.black.setFill()
            context.fill(CGRect(x: 96, y: 0, width: 96, height: 128))
        }
        return try XCTUnwrap(image.cgImage)
    }

    private func red(_ image: CGImage, _ x: Int, _ y: Int) throws -> UInt8 {
        let pixel = try XCTUnwrap(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        var rgba = [UInt8](repeating: 0, count: 4)
        try rgba.withUnsafeMutableBytes { buffer in
            let cg = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                             bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                                         CGBitmapInfo.byteOrder32Big.rawValue))
            cg.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return rgba[0]
    }

    func testReverseCropAndCoverUseVisibleTopLeftCoordinatesAndLeaveSourceAlone() async throws {
        let source = try sample()
        let crop = PhotoMarkupEdit(tool: .crop, points: [CGPoint(x: 0.5, y: 1), .zero])
        let cover = PhotoMarkupEdit(tool: .cover, points: [.zero, CGPoint(x: 0.5, y: 0.5)])
        let result = try await PhotoMarkupEdit.render([crop, cover], on: source)
        XCTAssertEqual(result.width, 96)
        XCTAssertEqual(result.height, 128)
        XCTAssertEqual(try red(source, 20, 20), 255)
        XCTAssertEqual(try red(result, 20, 20), 0)
        XCTAssertEqual(try red(result, 20, 96), 255)
        XCTAssertEqual(try red(result, 75, 20), 255)
        let jpeg = try await PhotoMarkupEdit.encode(result)
        XCTAssertTrue(jpeg.starts(with: [0xff, 0xd8]))
        XCTAssertLessThanOrEqual(jpeg.count, ImagePrompt.maxBytes)
        let saved = try await PhotoMarkupEdit.load(jpeg)
        XCTAssertEqual(saved.width, 96)
        XCTAssertLessThan(try red(saved, 20, 20), 8)
        let undone = try await PhotoMarkupEdit.render([crop], on: source)
        XCTAssertEqual(try red(undone, 20, 20), 255)
    }

    func testBlurSoftensOnlyTheSelectedPartOfAnEdge() async throws {
        let source = try sample()
        let blur = PhotoMarkupEdit(tool: .blur, points: [CGPoint(x: 0.25, y: 0), CGPoint(x: 0.75, y: 0.5)])
        let result = try await PhotoMarkupEdit.render([blur], on: source)
        XCTAssertGreaterThan(try red(result, 97, 32), 10)
        XCTAssertLessThan(try red(result, 95, 32), 245)
        XCTAssertEqual(try red(result, 97, 96), 0)
        XCTAssertEqual(try red(result, 95, 96), 255)
    }

    func testAnnotationIsFlattenedIntoSavedPixels() async throws {
        let source = try sample()
        let points = [CGPoint(x: 0.75, y: 0.25), CGPoint(x: 0.75, y: 0.75)]
        for tool in [PhotoMarkupEdit.Tool.draw, .arrow] {
            let line = PhotoMarkupEdit(tool: tool, points: points, ink: .white)
            let result = try await PhotoMarkupEdit.render([line], on: source)
            XCTAssertGreaterThan(try red(result, 144, 64), 100)
        }
        let text = PhotoMarkupEdit(tool: .text, points: [.zero], text: "Look")
        let label = try await PhotoMarkupEdit.render([text], on: source)
        XCTAssertNotEqual(UIImage(cgImage: source).pngData(), UIImage(cgImage: label).pngData())
    }

    func testOnlySelectedDraftPhotoChangesAndStaleResultCannotBeApplied() async throws {
        var provider = Provider(name: "Test", base: "https://fixture.example/v1")
        provider.useManual("vision")
        let library = Library(providers: [provider], chosen: provider.id)
        let studio = Studio(vault: MemoryVault(), client: FixtureService(), temporary: library)
        let original = try sample()
        let jpeg = try await PhotoMarkupEdit.encode(original)
        studio.draftPhotos = [jpeg, jpeg]
        studio.draft = "Photo captions:\nPhoto 2: My receipt"
        let target = try PhotoMarkupTarget(studio: studio, index: 1)
        studio.pendingPhotoImports.insert(target.id)
        XCTAssertFalse(studio.canSend)
        let crop = PhotoMarkupEdit(tool: .crop, points: [.zero, CGPoint(x: 0.5, y: 0.5)])
        let pixels = try await PhotoMarkupEdit.render([crop], on: original)
        let result = try await PhotoMarkupEdit.encode(pixels)
        try target.apply(result, to: studio)
        XCTAssertEqual(studio.draftPhotos, [jpeg, result])
        XCTAssertEqual(studio.draft, "Photo captions:\nPhoto 2: My receipt")
        XCTAssertThrowsError(try target.apply(jpeg, to: studio))
        studio.pendingPhotoImports.remove(target.id)
        XCTAssertTrue(studio.canSend)
        let stale = try PhotoMarkupTarget(studio: studio, index: 0)
        studio.pendingPhotoImports.insert(stale.id)
        studio.draft = "New question"
        XCTAssertThrowsError(try stale.apply(result, to: studio))
        XCTAssertEqual(studio.draftPhotos, [jpeg, result])
    }
}
