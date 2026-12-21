import UIKit
import XCTest
@testable import Permuse

@MainActor final class MediaCaptureTests: XCTestCase {
    func testReadsOnlyChosenPagesInScanOrder() async throws {
        var visited: [Int] = []
        let result = try await MediaCaptureOCR.read(pageCount: 5, selected: [4, 1, 2]) { i, _ in
            visited.append(i)
            return ["Private", " First ", "  \n", "Private", "Last"][i]
        }
        XCTAssertEqual(visited, [1, 2, 4])
        XCTAssertEqual(result, "First\n\nLast")
    }

    func testInvalidSelectionNeverAsksForAPage() async {
        let tooMany = Set(0...MediaCaptureOCR.maxSelectedPages)
        let invalid: [(Int, Set<Int>)] = [(1, []), (2, [0, 2]), (2, [-1]), (tooMany.count, tooMany),
                                           (MediaCaptureOCR.maxScanPages + 1, [0])]
        for (count, pages) in invalid {
            do {
                _ = try await MediaCaptureOCR.read(pageCount: count, selected: pages) { _, _ in
                    XCTFail("An invalid selection requested a page image")
                    return "Unchosen text"
                }
                XCTFail("Invalid selection was accepted")
            } catch { XCTAssertTrue(error is LocalFailure) }
        }
    }

    func testByteLimitCountsUnicodeAndPageSeparators() async throws {
        let nearLimit = String(repeating: "é", count: MediaCaptureOCR.maxTextBytes / 2 - 2)
        let exact = try await MediaCaptureOCR.read(pageCount: 2, selected: [0, 1]) { i, _ in i == 0 ? nearLimit : "é" }
        XCTAssertEqual(exact.utf8.count, MediaCaptureOCR.maxTextBytes)
        do {
            _ = try await MediaCaptureOCR.read(pageCount: 2, selected: [0, 1]) { i, _ in i == 0 ? nearLimit : "日" }
            XCTFail("Oversize OCR must not silently truncate or enter the preview")
        } catch { XCTAssertTrue(error is LocalFailure) }
    }

    func testCancelDiscardsAnInFlightPageAndSkipsTheRest() async {
        var visited: [Int] = []
        let task = Task {
            try await MediaCaptureOCR.read(pageCount: 3, selected: [0, 1, 2]) { i, _ in
                visited.append(i)
                withUnsafeCurrentTask { $0?.cancel() }
                return "Late result"
            }
        }
        do { _ = try await task.value; XCTFail("Canceled scan produced a preview") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(visited, [0])
    }

    func testCanceledCameraCannotCompleteANewerSheet() {
        let captures = MediaCaptureImages()
        let old = MediaCaptureSheet(kind: .photo), next = MediaCaptureSheet(kind: .scan)
        captures.sheet = old
        captures.reset()
        captures.sheet = next
        captures.receive(.failed("Old camera result"), from: old)
        XCTAssertEqual(captures.sheet?.id, next.id)
        XCTAssertNil(captures.message)
        captures.receive(.cancelled, from: next)
        XCTAssertNil(captures.sheet)
        XCTAssertNil(captures.photo)
        XCTAssertNil(captures.scan)
    }

    func testPhotoPreviewIsAnUprightBoundedJPEG() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 1800, height: 600)
        let original = UIGraphicsImageRenderer(size: size, format: format).image { context in
            context.cgContext.setFillColor(UIColor.red.cgColor)
            context.cgContext.fill(CGRect(origin: .zero, size: size))
        }
        let rotated = UIImage(cgImage: try XCTUnwrap(original.cgImage), scale: 1, orientation: .right)
        let jpeg = try await MediaCaptureOCR.preparePhoto(rotated)
        let image = try XCTUnwrap(UIImage(data: jpeg)), pixels = try XCTUnwrap(image.cgImage)
        XCTAssertTrue(jpeg.starts(with: [0xff, 0xd8]))
        XCTAssertLessThan(jpeg.count, 2_000_000)
        XCTAssertEqual(image.imageOrientation, .up)
        XCTAssertEqual(pixels.height, 1600)
        XCTAssertLessThan(pixels.width, pixels.height)
    }
}
