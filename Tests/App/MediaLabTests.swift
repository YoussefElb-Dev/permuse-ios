import Foundation
import XCTest
@testable import Permuse

final class MediaLabTests: XCTestCase {
    func testCaptionsTravelWithDuplicatePhotosAndSurviveDraftRoundTrip() throws {
        let a = Data([5]), b = Data([6])
        var draft = DraftPhotoLayout([a, a, b], text: "Question\n")
        draft.items[0].caption = "first"
        draft.items[2].caption = "last"
        draft.move(0, by: 1)
        draft.remove(0)
        draft.move(1, by: -1)
        XCTAssertEqual(draft.photos, [b, a])
        let text = try draft.rendered()
        XCTAssertTrue(text.contains("Photo 1: last"))
        var restored = DraftPhotoLayout(draft.photos, text: text)
        XCTAssertEqual(restored.items.map(\.caption), ["last", "first"])
        restored.remove(0); restored.remove(0)
        XCTAssertEqual(try restored.rendered(), "Question\n")
    }

    func testInvalidCaptionBlockPreservedAndOversizeRejected() throws {
        let original = "Notes\n\nPhoto captions:\nPhoto 2: extra"
        var draft = DraftPhotoLayout([Data()], text: original)
        XCTAssertEqual(try draft.rendered(), original)
        draft.items[0].caption = String(repeating: "é", count: 60_000)
        XCTAssertThrowsError(try draft.rendered())
    }

    func testAllAttachmentsIncludeEveryOccurrenceAndUpload() {
        let a = UUID(), b = UUID()
        let file = StoredUpload(id: UUID(), name: "Table.csv", mime: "text/csv")
        let first = Entry(role: .user, text: "first", photoIDs: [a, b], upload: file)
        let next = Entry(role: .user, text: "again", photoIDs: [a])
        let items = ConversationAttachment.collect([first, next])
        XCTAssertEqual(items.map(\.kind), [.photo(a), .photo(b), .file(file), .photo(a)])
        XCTAssertEqual(Set(items.map(\.id)).count, 4)
    }

    func testTableAlignsUnorderedBoxesAndLeavesMissingCellEmpty() throws {
        func cell(_ value: String, _ x: Double, _ y: Double) -> TableOCR.Cell {
            .init(text: value, box: CGRect(x: x, y: y, width: 0.1, height: 0.05))
        }
        let cells = [cell("2", 0.61, 0.4), cell("A", 0.1, 0.8), cell("B", 0.6, 0.79)]
        XCTAssertEqual(try TableOCR.rows(cells), [["A", "B"], ["", "2"]])
        XCTAssertThrowsError(try TableOCR.rows([]))
    }

    func testCSVQuotesAndGuardsFormulaCells() {
        XCTAssertEqual(TableOCR.csv([["a,b", "say \"hi\""], ["\n=x", "-42"]]),
                       "\"a,b\",\"say \"\"hi\"\"\"\r\n\"'\n=x\",\"-42\"")
    }

    func testSummaryDraftContainsOnlyReviewedTextAndNoEmptyTranscript() throws {
        XCTAssertThrowsError(try AudioDraft.summary("  \n"))
        let draft = try AudioDraft.summary(" Edited words ")
        XCTAssertTrue(draft.contains("Summarize"))
        XCTAssertTrue(draft.hasSuffix("\nEdited words"))
        XCTAssertThrowsError(try AudioDraft.summary(String(repeating: "é", count: 50_000)))
    }

    @MainActor func testTemporaryScopeDoesNotExportOrWriteIntoAnotherChat() throws {
        let studio = Studio(temporary: Library())
        let scope = try XCTUnwrap(MediaScope(studio))
        XCTAssertTrue(scope.temporary)
        studio.draft = "Existing"
        try scope.append("Review", to: studio)
        XCTAssertEqual(studio.draft, "Existing\n\nReview")
        let another = Studio(temporary: Library())
        XCTAssertThrowsError(try scope.append("Private", to: another))
        XCTAssertEqual(another.draft, "")
    }

    func testImageTreeBranchesOrphansAndHandlesCyclesWithoutDuplicates() throws {
        func item(_ parent: UUID? = nil, edit: Bool = false) -> ImageStudioItem {
            let recipe = ImageStudioRecipe(model: "art", prompt: "Sun", aspect: .automatic, quality: .automatic)
            return ImageStudioItem(id: UUID(), date: Date(), providerID: UUID(), providerName: "test",
                                   recipe: recipe, wasEdit: edit, parentID: parent)
        }
        let root = item(), variation = item(root.id), edit = item(root.id, edit: true)
        let leaf = item(edit.id), orphan = item(UUID())
        let rows = ImageStudioTree.rows([leaf, edit, variation, root, orphan])
        XCTAssertEqual(rows.map(\.depth), [0, 1, 2, 1, 0])
        XCTAssertEqual(rows.map(\.id), [root.id, edit.id, leaf.id, variation.id, orphan.id])
        var cycle = root; cycle.parentID = leaf.id
        XCTAssertEqual(Set(ImageStudioTree.rows([cycle, edit, leaf]).map(\.id)).count, 3)
        let old = try JSONEncoder().encode(root)
        XCTAssertNil(try JSONDecoder().decode(ImageStudioItem.self, from: old).parentID)
        XCTAssertEqual(try JSONDecoder().decode(ImageStudioItem.self, from: JSONEncoder().encode(edit)), edit)
    }

    func testAppendingTextAfterCaptionsStillAllowsMovingAndRemovingPhotos() throws {
        var draft = DraftPhotoLayout([Data([1]), Data([2])], text: "prompt")
        draft.items[0].caption = "receipt"
        let rendered = try draft.rendered()
        var next = DraftPhotoLayout(draft.photos, text: rendered + "\n\nAdditional notes")
        // Text appended after the block is ordinary text: it must not be read as a caption,
        // and the captions recovered from the draft still match the photos they describe.
        XCTAssertEqual(next.items.map(\.caption), draft.items.map(\.caption))
        XCTAssertEqual(next.items.map(\.data), draft.items.map(\.data))
        next.move(0, by: 1)
        XCTAssertEqual(try next.rendered(), "prompt\n\nAdditional notes\n\nPhoto captions:\nPhoto 2: receipt")
        next.remove(1)
        XCTAssertEqual(try next.rendered(), "prompt\n\nAdditional notes")
    }

    func testPastedScreenshotIsReencodedForChat() async throws {
        let data = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAABAAAAAMCAIAAADkharWAAAAGklEQVR4nGM0SJjAQApgIkk1w6gG4sBwCFYAsNoBONN1GBkAAAAASUVORK5CYII="))
        let provider = NSItemProvider(item: data as NSData, typeIdentifier: "public.png")
        let result = try await ChatPhotoImport.pasted([provider])
        XCTAssertEqual(result.count, 1)
        XCTAssertTrue(try XCTUnwrap(result.first).starts(with: [255, 216]))
    }
}
