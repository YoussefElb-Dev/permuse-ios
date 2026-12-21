import Foundation
import UIKit
import XCTest
@testable import Permuse

@MainActor final class SourceImportTests: XCTestCase {
    private func scratchDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return root
    }

    private func importFile(_ bytes: Data, named name: String, project: UUID? = nil) throws -> SourceFile {
        let root = try scratchDirectory(), shelf = root.appendingPathComponent("Shelf", isDirectory: true)
        let input = root.appendingPathComponent(name)
        try bytes.write(to: input)
        let file = try SourceImport.read(input, project: project, folder: shelf)
        try FileManager.default.removeItem(at: input)
        XCTAssertEqual(file.name, name)
        XCTAssertEqual(file.project, project)
        XCTAssertEqual(try Data(contentsOf: SourceImport.location(file, folder: shelf)), bytes)
        return file
    }

    func testPDFKeepsOriginalPageNumbersAcrossABlankPage() throws {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 200, height: 200))
        let words = ["Orchid", "", "Cobalt"]
        let pdf = renderer.pdfData { context in
            for word in words {
                context.beginPage()
                (word as NSString).draw(at: CGPoint(x: 20, y: 20), withAttributes: [.font: UIFont.systemFont(ofSize: 16)])
            }
        }
        let file = try importFile(pdf, named: "Field notes.pdf", project: UUID())
        XCTAssertEqual(file.kind, "PDF")
        XCTAssertEqual(file.pages.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }, words)
        let tag = String(file.id.uuidString.prefix(8))
        for (index, page) in file.pages.enumerated() {
            XCTAssertEqual(file.excerpt(index), "[\(tag) p.\(index + 1)] \(page)")
        }
    }

    func testUTF16TextWithUnknownExtensionIsIndexedAndOriginalEncodingRetained() throws {
        let text = "Résumé\n東京"
        var bytes = Data([0xff, 0xfe])
        bytes.append(try XCTUnwrap(text.data(using: .utf16LittleEndian)))
        let file = try importFile(bytes, named: "notes.permusefixture")
        XCTAssertEqual(file.kind, "Text")
        XCTAssertEqual(file.pages, [text])
    }

    func testOpaqueFileIsRetainedWithoutIndexingBinaryAsText() throws {
        // Valid UTF-8 with embedded binary controls must not become a model excerpt.
        let file = try importFile(Data([0x41, 0x00, 0x42, 0x01]), named: "sample.permusefixture")
        XCTAssertEqual(file.kind, "Original")
        XCTAssertTrue(file.pages.isEmpty)
    }

    func testFileOneByteOverLimitIsRejectedWithoutSavingACopy() throws {
        let shelf = try scratchDirectory(), input = try scratchDirectory().appendingPathComponent("large.bin")
        try Data().write(to: input)
        let handle = try FileHandle(forWritingTo: input)
        try handle.truncate(atOffset: 32_000_001)
        try handle.close()

        XCTAssertThrowsError(try SourceImport.read(input, project: nil, folder: shelf)) { error in
            XCTAssertTrue(error.localizedDescription.contains("32 MB"), error.localizedDescription)
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: shelf.path).isEmpty)
    }
}
