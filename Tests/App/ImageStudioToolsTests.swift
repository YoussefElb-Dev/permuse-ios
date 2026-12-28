import Foundation
import UserNotifications
import XCTest
@testable import Permuse

@MainActor final class ImageStudioToolsTests: XCTestCase {
    private func item(_ date: Date, model: String, prompt: String) -> ImageStudioItem {
        ImageStudioItem(id: UUID(), date: date, providerID: UUID(), providerName: "Test studio",
                        recipe: .init(model: model, prompt: prompt), wasEdit: false)
    }

    func testSearchCombinesModelOrPromptWithLocalCalendarDate() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: -3600))
        let first = item(Date(timeIntervalSince1970: 3599), model: "lab/gpt-image-1", prompt: "Golden hills")
        let second = item(Date(timeIntervalSince1970: 3601), model: "lab/ink", prompt: "Blue hills")
        let all = [second, first]
        XCTAssertEqual(ImageStudioFilter().matches(in: all), all)
        XCTAssertEqual(ImageStudioFilter(query: " GOLDEN ").matches(in: all), [first])
        XCTAssertEqual(ImageStudioFilter(query: "GPT Image 1").matches(in: all), [first])
        let day = Date(timeIntervalSince1970: 4500)
        XCTAssertEqual(ImageStudioFilter(query: "hills", day: day).matches(in: all, calendar: calendar), [second])
        XCTAssertTrue(ImageStudioFilter(query: "gpt", day: day).matches(in: all, calendar: calendar).isEmpty)
        XCTAssertNil(ImageStudioPair(first, first))
        let pair = try XCTUnwrap(ImageStudioPair(second, first))
        XCTAssertEqual(pair.first, second)
        XCTAssertEqual(pair.second, first)
    }

    func testCompletionBannersAreOptInAndGeneric() throws {
        let id = UUID()
        XCTAssertNil(ImageStudioNotifications.request(for: id, enabled: false))
        let request = try XCTUnwrap(ImageStudioNotifications.request(for: id, enabled: true))
        XCTAssertEqual(request.content.title, "Image ready")
        XCTAssertEqual(request.content.body, "Your image is saved in Permuse.")
        XCTAssertTrue(request.content.userInfo.isEmpty)
        XCTAssertNil(request.trigger)
    }

    func testElapsedStateAndCompletionOnlyAfterSave() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let disk = ShelfDisk(folder: folder)
        let provider = Provider(name: "Pictures", base: "https://example.test/v1")
        try disk.save(Library(providers: [provider]))
        let studio = Studio(disk: disk, vault: MemoryVault(), client: FixtureService())
        var saved = [UUID]()
        let session = ImageStudioSession(client: ImageStudioClient(transport: ImageStudioToolsTransport())) { saved.append($0) }
        let gallery = ImageStudioGallery(libraryFolder: folder)
        await session.reload(gallery)
        let recipe = ImageStudioRecipe(model: "lab/art", prompt: "Birch tree", style: .ink)
        let job = try XCTUnwrap(session.start(studio: studio, providerID: provider.id, recipe: recipe, editPNG: nil, gallery: gallery))
        XCTAssertNotNil(session.startedAt)
        XCTAssertNil(session.savedPrintID)
        XCTAssertTrue(saved.isEmpty)
        await job.value
        XCTAssertNil(session.startedAt)
        let item = try XCTUnwrap(session.items.first)
        XCTAssertEqual(item.recipe.style, .ink)
        XCTAssertEqual(session.savedPrintID, item.id)
        XCTAssertEqual(saved, [item.id])
        let cancelled = try XCTUnwrap(session.start(studio: studio, providerID: provider.id, recipe: recipe, editPNG: nil, gallery: gallery))
        session.cancel()
        await cancelled.value
        XCTAssertNil(session.savedPrintID)
        XCTAssertNil(session.startedAt)
        XCTAssertEqual(saved, [item.id])
        session.draft.style = .anime
        session.suspend()
        XCTAssertNil(session.draft.style)
    }
}

private struct ImageStudioToolsTransport: ImageStudioTransport {
    func load(_ request: URLRequest, limit: Int) async throws -> Data {
        let png = "iVBORw0KGgoAAAANSUhEUgAAABAAAAAMCAIAAADkharWAAAAGklEQVR4nGM0SJjAQApgIkk1w6gG4sBwCFYAsNoBONN1GBkAAAAASUVORK5CYII="
        return try JSONSerialization.data(withJSONObject: ["data": [["b64_json": png]]])
    }
}
