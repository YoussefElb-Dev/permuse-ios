import Foundation
import PDFKit
import XCTest
@testable import Permuse

final class DocumentLabTests: XCTestCase {
    private var conversation: ChatThread {
        ChatThread(instructions: "PRIVATE", sharedText: "PRIVATE", route: .init(providerID: UUID(), providerName: "Lab", model: "Example"),
                   title: "Q&A <東京>", messages: [
                    Entry(role: .system, text: "PRIVATE"),
                    Entry(role: .user, text: "=1+1,\"Hi\"\nnext", note: "PRIVATE"),
                    Entry(role: .assistant, text: "A & B < C\u{1} 🪴"),
                    Entry(role: .assistant, text: "PRIVATE", state: .writing)
                   ])
    }

    func testCSVQuotesFieldsAndNeutralizesFormulas() throws {
        let csv = String(decoding: try ConversationExport(conversation).data(.csv), as: UTF8.self)
        XCTAssertTrue(csv.contains("\"'=1+1,\"\"Hi\"\"\nnext\"\r\n"))
        XCTAssertTrue(csv.contains("東京"))
        XCTAssertFalse(csv.contains("PRIVATE"))
        for field in [" +1", "\t-2", "@SUM(A1)", "\r=1"] {
            XCTAssertTrue(ConversationExport.csvField(field).hasPrefix("\"'"))
        }
    }

    func testLongTranscriptPaginatesThroughLastWord() throws {
        var chat = conversation
        chat.messages.append(Entry(role: .user, text: String(repeating: "apple\n", count: 150) + "Finis"))
        let pdf = try XCTUnwrap(PDFDocument(data: ConversationExport(chat).data(.pdf)))
        XCTAssertGreaterThan(pdf.pageCount, 1)
        let text = try XCTUnwrap(pdf.string)
        XCTAssertTrue(text.contains("Finis"))
        XCTAssertFalse(text.contains("PRIVATE"))
    }

    func testOfficePackagesReopenAndRoundTripThroughSourceImport() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var chat = conversation
        chat.messages.append(Entry(role: .user, text: String(repeating: "apple\n", count: 40) + "Finis"))
        for format in [ConversationExport.Format.docx, .pptx] {
            let data = try ConversationExport(chat).data(format)
            XCTAssertTrue(data.starts(with: [0x50, 0x4b, 3, 4]))
            let url = root.appendingPathComponent("Example." + format.rawValue)
            try data.write(to: url)
            let file = try SourceImport.read(url, project: nil, folder: root)
            let text = file.pages.joined(separator: "\n")
            XCTAssertTrue(text.contains("Q&A <東京>"))
            XCTAssertTrue(text.contains("A & B < C"))
            XCTAssertTrue(text.contains("Finis"))
            XCTAssertFalse(text.contains("PRIVATE"))
            if format == .pptx { XCTAssertGreaterThan(file.pages.count, 4) }
        }
    }

    func testDiffPreservesOrderDuplicatesAndBlankLines() throws {
        let rows = try DocumentComparison.compare(["one\r\nold\r\none"], ["one\nnew\none\n"])
        XCTAssertEqual(rows.map(\.kind), [.unchanged, .removed, .added, .unchanged, .added])
        XCTAssertEqual(rows.map(\.text), ["one", "old", "new", "one", ""])
        XCTAssertEqual(try DocumentComparison.compare(["a", "b"], ["a", "b"]).map(\.kind), [.unchanged, .unchanged])
    }

    func testSemanticOnlyHitAndFallbackWithPageAttribution() throws {
        let passages = [PersonalKnowledge.Passage(source: "Plants · p. 2", text: "orchid"),
                        PersonalKnowledge.Passage(source: "Note", text: "CAFÉ" )]
        let matches = try PersonalKnowledge.rank("flower", passages) { $0 == "café" ? [0,1] : [1,0] }
        XCTAssertEqual(matches.map(\.source), ["Plants · p. 2"])
        XCTAssertTrue(try PersonalKnowledge.rank("flower", passages) { _ in nil }.isEmpty)
        XCTAssertEqual(try PersonalKnowledge.rank("cafe", passages) { _ in nil }.first?.text, "CAFÉ")
        XCTAssertTrue(try PersonalKnowledge.rank(" ", passages) { _ in [1] }.isEmpty)
    }

    @MainActor func testSearchScopeExcludesHiddenOrOrphanNotesAndRequiresChatSelection() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = ShelfDisk(folder: root), project = UUID()
        let chat = conversation
        var hidden = conversation
        hidden.project = project
        let notes = [PrivateDraftNote(threadID: chat.id, projectID: nil, title: "Work", text: "visible"),
                     PrivateDraftNote(threadID: hidden.id, projectID: nil, title: "Hidden", text: "PRIVATE"),
                     PrivateDraftNote(threadID: nil, projectID: project, title: "Locked", text: "PRIVATE"),
                     PrivateDraftNote(threadID: UUID(), projectID: nil, title: "Orphan", text: "PRIVATE")]
        let files = [SourceFile(name: "Book", pages: ["", "page"], kind: "PDF", detail: ""),
                     SourceFile(name: "Hidden", project: project, pages: ["PRIVATE"], kind: "PDF", detail: "")]
        try disk.save(Library(privateNotes: notes, threads: [chat, hidden], workbench: Workbench(files: files)))
        let studio = Studio(disk: disk, vault: MemoryVault(), client: FixtureService(), privacy: .init(protectedProjects: [project]))
        let sources = PersonalKnowledge.passages(studio, selected: [hidden.id])
        XCTAssertEqual(Set(sources.map(\.text)), ["visible", "page"])
        let all = PersonalKnowledge.passages(studio, selected: [chat.id, hidden.id])
        XCTAssertEqual(all.count, 4)
        XCTAssertFalse(all.contains { $0.text.contains("PRIVATE") })
        XCTAssertTrue(PersonalKnowledge.passages(studio.temporary(), selected: [chat.id]).isEmpty)
    }
}
