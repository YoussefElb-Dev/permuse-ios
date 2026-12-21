import XCTest
@testable import Permuse

@MainActor final class ReadingTests: XCTestCase {
    func testOnlyHighlightedUTF16RangeIsUsed() throws {
        let text = "private 👋🏽 café outside"
        let selection = try XCTUnwrap(AsideSelection.extract(text, range: (text as NSString).range(of: "👋🏽 café")))
        XCTAssertEqual(selection, "👋🏽 café")
        XCTAssertNil(AsideSelection.extract(text, range: NSRange(location: 0, length: 0)))
        XCTAssertNil(AsideSelection.extract(text, range: NSRange(location: 8, length: 1)))
        XCTAssertNil(AsideSelection.extract(text, range: NSRange(location: NSNotFound, length: 1)))
        XCTAssertNil(AsideSelection.extract("   ", range: NSRange(location: 0, length: 2)))
    }

    func testAsideUsesPinnedModelWithoutOriginalHistoryInstructionsOrDraft() throws {
        let disk = ShelfDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        let pinned = Provider(name: "Pinned", base: "https://pinned.example/v1")
        let other = Provider(name: "Other", base: "https://other.example/v1")
        let thread = ChatThread(instructions: "private instructions",
                                route: .init(providerID: pinned.id, providerName: pinned.name, model: "pinned-model"),
                                messages: [Entry(role: .assistant, text: "private hello outside")])
        try disk.save(Library(providers: [pinned, other], chosen: other.id, threads: [thread], lastThread: thread.id))
        let studio = Studio(disk: disk)
        studio.draft = "private draft"
        let session = try XCTUnwrap(AsideSelection.session(from: studio, sourceID: thread.id))
        XCTAssertTrue(session.ephemeral)
        XCTAssertFalse(session.autoLocationEnabled)
        XCTAssertTrue(session.draft.isEmpty)
        session.draft = AsideSelection.prompt(selection: "hello", question: "Why?")
        let request = try session.prepareReviewedSend()
        XCTAssertEqual(request.provider.id, pinned.id)
        XCTAssertEqual(request.model, "pinned-model")
        XCTAssertEqual(request.turns.map(\.content), ["Selected passage:\nhello\n\nWhy?"])
        XCTAssertEqual(studio.draft, "private draft")
        XCTAssertNil(AsideSelection.session(from: studio, sourceID: UUID()))
    }

    func testTimelineKeepsOriginalIDsAndTurnNumbersWhenFiltered() {
        let entries = [Entry(role: .user, text: "start"), Entry(role: .assistant, text: "answer"),
                       Entry(role: .user, text: "", photoIDs: [UUID()]), Entry(role: .assistant, text: "", state: .failed)]
        let thread = ChatThread(route: .init(providerID: UUID(), providerName: "A", model: "m"), messages: entries)
        let items = ReadingMoment.timeline(thread, bookmarks: [entries[1].id], branches: [entries[2].id], milestones: [entries[1].id])
        XCTAssertEqual(items.map(\.id), entries.map(\.id))
        XCTAssertEqual(items.map(\.number), [1, 2, 3, 4])
        XCTAssertTrue(items[1].labels.contains("Bookmark"))
        XCTAssertTrue(items[1].labels.contains("Milestone"))
        XCTAssertTrue(items[2].labels.contains("Branch"))
        XCTAssertTrue(items[2].labels.contains("Attachment"))
        XCTAssertTrue(items[3].labels.contains("Failed"))
    }

    func testRatingsRespectVisibilityBranchIDsAndRecordedModels() throws {
        let entry = Entry(role: .assistant, text: "secret", model: "actual-model")
        let route = ChatRoute(providerID: UUID(), providerName: "hidden-provider", model: "default")
        let thread = ChatThread(route: route, messages: [entry])
        let fork = try XCTUnwrap(thread.branch(through: entry.id, to: route))
        var marks = ReadingMarks()
        marks.rate(.helpful, thread: thread.id, entry: entry.id)
        marks.rate(.unhelpful, thread: fork.id, entry: entry.id)
        let data = try JSONEncoder().encode(marks)
        let encoded = String(decoding: data, as: UTF8.self)
        for secret in ["secret", "actual-model", "hidden-provider"] { XCTAssertFalse(encoded.contains(secret)) }
        marks = try JSONDecoder().decode(ReadingMarks.self, from: data)
        XCTAssertEqual(marks.stats(in: [thread])["actual-model"]?.helpful, 1)
        XCTAssertEqual(marks.stats(in: [thread])["actual-model"]?.unhelpful, 0)
        XCTAssertEqual(marks.stats(in: [thread, fork])["actual-model"]?.unhelpful, 1)
        XCTAssertTrue(marks.stats(in: []).isEmpty)
        marks.rate(nil, thread: thread.id, entry: entry.id)
        XCTAssertTrue(marks.stats(in: [thread]).isEmpty)
    }

    func testFollowUpsAreLocalAndOnlyForFinishedAnswers() {
        let code = Entry(role: .assistant, text: "```swift\nlet secret = 1\n```")
        XCTAssertTrue(ReadingFollowUp.choices(for: code).contains(.tests))
        XCTAssertFalse(ReadingFollowUp.choices(for: code).contains { $0.prompt.contains("secret") })
        XCTAssertTrue(ReadingFollowUp.choices(for: Entry(role: .assistant, text: "part", state: .writing)).isEmpty)
        XCTAssertTrue(ReadingFollowUp.choices(for: Entry(role: .assistant, text: "   ")).isEmpty)
        XCTAssertTrue(ReadingFollowUp.choices(for: Entry(role: .user, text: "question")).isEmpty)
    }

    func testReadingDensityAndLineSpacingAreIndependentOfDynamicTypeSize() {
        var style = ReadingStyle()
        let normal = style.messageSpacing
        style.density = .compact
        XCTAssertLessThan(style.messageSpacing, normal)
        style.spacing = .open
        XCTAssertGreaterThan(style.lineSpacing(.standard), ChatReadingSize.standard.lineSpacing)
        XCTAssertGreaterThan(style.lineSpacing(.extraLarge), style.lineSpacing(.standard))
    }

    func testReplyImageRendersFormattedTextAndRejectsExcessiveDimensions() throws {
        let image = try XCTUnwrap(ReadingImage.render("# Title\n**Example**\n```swift\nprint(42)\n```"))
        XCTAssertEqual(image.size.width, 540, accuracy: 1)
        XCTAssertGreaterThan(image.size.height, 80)
        XCTAssertNil(ReadingImage.render(String(repeating: "x", count: 50_000)))
        XCTAssertNil(ReadingImage.render(String(repeating: "line\n", count: 900)))
    }
}
