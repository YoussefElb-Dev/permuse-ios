import Foundation
import XCTest
@testable import Permuse

@MainActor final class ImageStudioTests: XCTestCase {
    private let recipe = ImageStudioRecipe(model: "image/ink", prompt: "Paint the harbor.", aspect: .portrait, quality: .low)
    private let sample = "iVBORw0KGgoAAAANSUhEUgAAABAAAAAMCAIAAADkharWAAAAGklEQVR4nGM0SJjAQApgIkk1w6gG4sBwCFYAsNoBONN1GBkAAAAASUVORK5CYII="

    private func folder() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func makeStudio(protected: Bool = false) throws -> (Studio, Provider) {
        var chat = Provider(name: "Chat", base: "https://chat.invalid/v1"); chat.useManual("chat/model")
        let image = Provider(name: "Pictures", base: "https://images.invalid/api/v1")
        let project = UUID(), route = ChatRoute(providerID: chat.id, providerName: chat.name, model: "chat/model")
        let thread = ChatThread(project: protected ? project : nil, route: route)
        let disk = ShelfDisk(folder: folder()), vault = MemoryVault()
        try vault.set("image-test-token", for: image.id); try vault.set("chat-test-token", for: chat.id)
        try disk.save(Library(providers: [chat, image], chosen: chat.id, threads: [thread], lastThread: thread.id))
        let studio = Studio(disk: disk, vault: vault, client: FixtureService(), privacy: ProjectPrivacy(protectedProjects: protected ? [project] : []))
        studio.tab = .images
        return (studio, image)
    }

    func testImageRequestUsesIndependentProviderAndLeavesChatAndDiskHistoryUntouched() async throws {
        let (studio, imageProvider) = try makeStudio(), initial = studio.library
        studio.draft = "My unsent message"; studio.imageDraft = Data([1,2])
        let transport = ImageStudioAppTransport(response: try JSONSerialization.data(withJSONObject: ["data": [["b64_json": sample]]]))
        let session = ImageStudioSession(client: ImageStudioClient(transport: transport))
        let gallery = ImageStudioGallery(libraryFolder: studio.disk.folder)
        await session.reload(gallery)
        let job = try XCTUnwrap(session.start(studio: studio, providerID: imageProvider.id, recipe: recipe, editPNG: nil, gallery: gallery))
        await job.value
        XCTAssertNil(session.error); XCTAssertFalse(session.busy)
        let item = try XCTUnwrap(session.items.first)
        XCTAssertEqual(item.providerID, imageProvider.id); XCTAssertEqual(item.recipe, recipe); XCTAssertFalse(item.wasEdit)
        let recorded = await transport.requests, request = try XCTUnwrap(recorded.first)
        XCTAssertEqual(recorded.count, 1); XCTAssertEqual(request.url?.absoluteString, "https://images.invalid/api/v1/images/generations")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer image-test-token")
        XCTAssertEqual(studio.library, initial); XCTAssertEqual(try studio.disk.read(), initial)
        XCTAssertEqual(studio.draft, "My unsent message"); XCTAssertEqual(studio.imageDraft, Data([1,2]))

        let reopened = ImageStudioGallery(libraryFolder: studio.disk.folder)
        let saved = try await reopened.items(); XCTAssertEqual(saved, [item])
        let flags = try reopened.directory.resourceValues(forKeys: [.isExcludedFromBackupKey]); XCTAssertEqual(flags.isExcludedFromBackup, true)
        let export = reopened.shareURL(for: item.id), entry = export.deletingLastPathComponent()
        XCTAssertEqual(ImageStudioGallery.writeOptions, [.atomic, .completeFileProtection])
        for url in [export, entry.appendingPathComponent("thumbnail.png"), entry.appendingPathComponent("details.json")] {
            let info = try FileManager.default.attributesOfItem(atPath: url.path)
            #if targetEnvironment(simulator)
            // Some simulator filesystems omit this attribute even for protected writes.
            if info[.protectionKey] == nil { continue }
            #endif
            let protection = (info[.protectionKey] as? FileProtectionType)?.rawValue ?? info[.protectionKey] as? String
            XCTAssertEqual(protection, FileProtectionType.complete.rawValue, url.lastPathComponent)
        }
        let details = try String(contentsOf: entry.appendingPathComponent("details.json"), encoding: .utf8)
        XCTAssertFalse(details.contains("image-test-token")); XCTAssertFalse(details.contains("chat-test-token"))
        let editable = try await reopened.editPNG(item.id); XCTAssertTrue(editable.starts(with: [137,80,78,71]))
        let jpeg = try await reopened.chatJPEG(item.id); XCTAssertTrue(jpeg.starts(with: [255,216])); XCTAssertLessThan(jpeg.count, 2_000_000)
        let thumb = try await reopened.preview(item.id, thumbnail: true); XCTAssertLessThanOrEqual(max(thumb.width, thumb.height), 240)
        try await reopened.remove(item.id)
        let after = try await reopened.items(); XCTAssertTrue(after.isEmpty); XCTAssertFalse(FileManager.default.fileExists(atPath: entry.path))
    }

    func testCancelledResponseCannotPopulateGalleryAfterTransportEventuallyReturns() async throws {
        let (studio, imageProvider) = try makeStudio(), gallery = ImageStudioGallery(libraryFolder: studio.disk.folder)
        let arrived = expectation(description: "Provider received request")
        let transport = ImageStudioAppTransport(response: try JSONSerialization.data(withJSONObject: ["data": [["b64_json": sample]]]), arrived: arrived)
        let session = ImageStudioSession(client: ImageStudioClient(transport: transport)); await session.reload(gallery)
        let job = try XCTUnwrap(session.start(studio: studio, providerID: imageProvider.id, recipe: recipe, editPNG: nil, gallery: gallery))
        await fulfillment(of: [arrived], timeout: 5)
        session.cancel(); await transport.release(); await job.value
        XCTAssertFalse(session.busy); XCTAssertNil(session.error); XCTAssertTrue(session.items.isEmpty)
        let saved = try await gallery.items(); XCTAssertTrue(saved.isEmpty)
    }

    func testRejectsOversizedPhotoAndInvalidImageWithoutPublishingPartialEntry() async throws {
        let gallery = ImageStudioGallery(libraryFolder: folder()), image = try XCTUnwrap(Data(base64Encoded: sample))
        let existing = try await gallery.save(image, recipe: recipe, providerID: UUID(), providerName: "Fixture", wasEdit: true)
        XCTAssertThrowsError(try ImageStudioMedia.read(gallery.shareURL(for: existing.id), limit: 4))
        do { _ = try await gallery.save(Data([1,2,3]), recipe: recipe, providerID: UUID(), providerName: "Fixture", wasEdit: false); XCTFail("Accepted invalid image bytes") }
        catch { XCTAssertEqual(error as? ImageStudioError, .invalidImage) }
        let entries = try await gallery.items(); XCTAssertEqual(entries, [existing])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: gallery.directory.path), [existing.id.uuidString])
    }

    func testImageCompositionResetsAtThePrivacyBoundary() {
        let session = ImageStudioSession()
        session.draft.prompt = "Private draft"
        session.draft.editing = true
        session.draft.source = .gallery(UUID())
        session.draft.quality = .high
        session.draft.aspect = .portrait
        session.suspend()
        XCTAssertTrue(session.draft.prompt.isEmpty)
        XCTAssertFalse(session.draft.editing)
        XCTAssertNil(session.draft.source)
        XCTAssertEqual(session.draft.quality, .automatic)
        XCTAssertEqual(session.draft.aspect, .automatic)
    }

    func testGalleryAppendKeepsFirstPhotoAndRejectsFullDraft() throws {
        let (studio, _) = try makeStudio()
        studio.draftPhotos = [Data([1])]
        studio.draft = "Describe both"
        let target = try ImageStudioChatTarget(studio: studio)
        XCTAssertTrue(target.canAppend)
        try target.attach(Data([2]), to: studio, confirmed: true, append: true)
        XCTAssertEqual(studio.draftPhotos, [Data([1]), Data([2])])
        XCTAssertEqual(studio.draft, "Describe both")
        XCTAssertEqual(studio.tab, .chat)
        studio.tab = .images
        studio.draftPhotos += [Data([3]), Data([4])]
        let full = try ImageStudioChatTarget(studio: studio)
        XCTAssertFalse(full.canAppend)
        XCTAssertThrowsError(try full.attach(Data([5]), to: studio, confirmed: true, append: true))
        XCTAssertEqual(studio.draftPhotos.count, 4)
        XCTAssertNil(studio.working)
    }

    func testAttachConfirmsReplacementPreservesFileAndDraftAndNeverSends() throws {
        let (studio, _) = try makeStudio()
        studio.imageDraft = Data([11]); studio.uploadDraft = UploadContent(name: "notes.txt", mime: "text/plain", data: Data([21])); studio.draft = "Keep this question"
        let target = try ImageStudioChatTarget(studio: studio)
        XCTAssertTrue(target.needsConfirmation)
        XCTAssertThrowsError(try target.attach(Data([12]), to: studio, confirmed: false))
        XCTAssertEqual(studio.imageDraft, Data([11])); XCTAssertEqual(studio.tab, .images)
        studio.imageDraft = Data([13]); XCTAssertThrowsError(try target.attach(Data([12]), to: studio, confirmed: true))
        try ImageStudioChatTarget(studio: studio).attach(Data([14]), to: studio, confirmed: true)
        XCTAssertEqual(studio.tab, .chat); XCTAssertEqual(studio.imageDraft, Data([14])); XCTAssertEqual(studio.uploadDraft?.data, Data([21]))
        XCTAssertEqual(studio.draft, "Keep this question"); XCTAssertNil(studio.working); XCTAssertTrue(studio.thread?.messages.isEmpty == true)
    }

    func testLockedOrChangedChatRejectsAttachment() throws {
        let (locked, _) = try makeStudio(protected: true)
        XCTAssertNotNil(locked.library.lastThread); XCTAssertNil(locked.thread)
        XCTAssertThrowsError(try ImageStudioChatTarget(studio: locked)); XCTAssertNil(locked.imageDraft)
        let (studio, _) = try makeStudio(), original = try ImageStudioChatTarget(studio: studio)
        studio.newChat(); studio.tab = .images
        XCTAssertThrowsError(try original.attach(Data([1]), to: studio, confirmed: true)); XCTAssertNil(studio.imageDraft)
    }

    func testSeedIsConsumedOnceAndNeverSubmitsARequest() async throws {
        let (studio, _) = try makeStudio(), transport = ImageStudioAppTransport(response: Data())
        let session = ImageStudioSession(client: ImageStudioClient(transport: transport))
        studio.imagePromptSeed = "Review this prompt"
        XCTAssertEqual(session.consumePromptSeed(from: studio), "Review this prompt")
        XCTAssertNil(studio.imagePromptSeed); XCTAssertNil(session.consumePromptSeed(from: studio))
        let (locked, _) = try makeStudio(protected: true)
        locked.imagePromptSeed = "Private text"
        XCTAssertNil(session.consumePromptSeed(from: locked)); XCTAssertNil(locked.imagePromptSeed)
        let requests = await transport.requests; XCTAssertTrue(requests.isEmpty); XCTAssertFalse(session.busy)
    }
}

private actor ImageStudioAppTransport: ImageStudioTransport {
    let response: Data
    let arrived: XCTestExpectation?
    var requests: [URLRequest] = []
    var continuation: CheckedContinuation<Void, Never>?
    var released = false
    init(response: Data, arrived: XCTestExpectation? = nil) { self.response = response; self.arrived = arrived }
    func load(_ request: URLRequest, limit: Int) async throws -> Data {
        requests.append(request)
        if let arrived {
            arrived.fulfill()
            if !released { await withCheckedContinuation { continuation = $0 } }
        }
        return response
    }
    func release() { released = true; continuation?.resume(); continuation = nil }
}
