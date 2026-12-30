import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import Permuse

@MainActor final class ChatPhotoImportTests: XCTestCase {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    private func studio(protected: Bool = false, supportsImages: Bool? = nil, fileParts: Bool = false) throws -> Studio {
        var provider = Provider(name: "Fixture", base: "https://fixture.invalid/v1")
        provider.fileParts = fileParts
        provider.useManual("fixture/vision")
        if let supportsImages {
            provider.modelCapabilities = ["fixture/vision": ModelCapabilities(supportsImages: supportsImages)]
        }
        let project = UUID()
        let thread = ChatThread(project: protected ? project : nil, route: .init(providerID: provider.id, providerName: provider.name, model: "fixture/vision"))
        let disk = ShelfDisk(folder: try folder())
        try disk.save(Library(providers: [provider], chosen: provider.id, threads: [thread], lastThread: thread.id))
        return Studio(disk: disk, vault: MemoryVault(), client: FixtureService(), privacy: ProjectPrivacy(protectedProjects: protected ? [project] : []))
    }

    private func image(_ color: UIColor = .systemRed, size: CGSize = CGSize(width: 64, height: 48)) throws -> Data {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        return try XCTUnwrap(UIGraphicsImageRenderer(size: size, format: format).image { context in
            color.setFill(); context.fill(CGRect(origin: .zero, size: size))
        }.pngData())
    }

    private func assertJPEG(_ data: Data, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertTrue(data.starts(with: [255, 216]), file: file, line: line)
        XCTAssertLessThanOrEqual(data.count, 1_000_000, file: file, line: line)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil), file: file, line: line)
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any], file: file, line: line)
        XCTAssertLessThanOrEqual(try XCTUnwrap(properties[kCGImagePropertyPixelWidth] as? Int), 2048, file: file, line: line)
        XCTAssertLessThanOrEqual(try XCTUnwrap(properties[kCGImagePropertyPixelHeight] as? Int), 2048, file: file, line: line)
        XCTAssertNil(properties[kCGImagePropertyGPSDictionary], file: file, line: line)
    }

    func testPreparationProducesBoundedJPEGWithoutUpscaling() throws {
        let prepared = try ImagePrompt.prepare(image(size: CGSize(width: 3600, height: 2400)))
        try assertJPEG(prepared)
        let small = try ImagePrompt.prepare(image())
        let decoded = try XCTUnwrap(UIImage(data: small)?.cgImage)
        XCTAssertEqual(decoded.width, 64); XCTAssertEqual(decoded.height, 48)
    }

    func testInvalidAndOversizedPhotosAreRejected() throws {
        XCTAssertThrowsError(try ImagePrompt.prepare(Data([1, 2, 3])))
        XCTAssertThrowsError(try ImagePrompt.prepare(Data(count: ImageStudioMedia.photoLimit + 1)))
    }

    func testPreparationAppliesOrientationAndRemovesSourceMetadata() throws {
        let original = try image(size: CGSize(width: 120, height: 80))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(original as CFData, nil))
        let pixels = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let encoded = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(encoded as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, pixels, [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 40.7, kCGImagePropertyGPSLatitudeRef: "N"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "Private source metadata"]
        ] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let prepared = try ImagePrompt.prepare(encoded as Data)
        try assertJPEG(prepared)
        let decoded = try XCTUnwrap(UIImage(data: prepared)?.cgImage)
        XCTAssertEqual(decoded.width, 80); XCTAssertEqual(decoded.height, 120)
        let output = try XCTUnwrap(CGImageSourceCreateWithData(prepared as CFData, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(output, 0, nil) as? [CFString: Any])
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        XCTAssertNil(exif?[kCGImagePropertyExifUserComment])
    }

    func testFilesImportPreservesSelectionOrderAndOriginalBytes() async throws {
        let root = try folder()
        let inputs = try [image(.systemRed), image(.systemBlue)]
        let urls = [root.appendingPathComponent("red.png"), root.appendingPathComponent("blue.png")]
        for (url, bytes) in zip(urls, inputs) { try bytes.write(to: url) }
        let imported = try await ChatPhotoImport.files(urls)
        XCTAssertEqual(imported.count, 2)
        for index in inputs.indices {
            try assertJPEG(imported[index])
            XCTAssertEqual(imported[index], try ImagePrompt.prepare(inputs[index]))
            XCTAssertEqual(try Data(contentsOf: urls[index]), inputs[index])
        }
    }

    func testBatchFailureLeavesDraftUnchanged() async throws {
        let studio = try studio(), root = try folder(), importer = ChatPhotoImporter()
        let good = root.appendingPathComponent("good.png"), bad = root.appendingPathComponent("bad.png")
        try image().write(to: good); try Data([1, 2, 3]).write(to: bad)
        studio.draftPhotos = [Data([9])]; studio.draft = "Keep my question"
        importer.files([good, bad], target: try ChatPhotoImportTarget(studio: studio), studio: studio)
        await waitUntil { !importer.busy }
        XCTAssertNotNil(importer.failure); XCTAssertEqual(studio.draftPhotos, [Data([9])])
        XCTAssertEqual(studio.draft, "Keep my question"); XCTAssertNil(studio.working)
    }

    func testPickerCancellationIsRecognizedWithoutSurfacingAnError() {
        XCTAssertTrue(ChatPhotoImport.isPickerCancellation(CocoaError(.userCancelled)))
        XCTAssertFalse(ChatPhotoImport.isPickerCancellation(CocoaError(.fileReadUnknown)))
    }

    func testFileSelectionOverLimitIsRejectedBeforeReading() async throws {
        let studio = try studio(), importer = ChatPhotoImporter()
        let missing = try folder().appendingPathComponent("missing.png")
        importer.files(Array(repeating: missing, count: 5), target: try ChatPhotoImportTarget(studio: studio), studio: studio)
        XCTAssertFalse(importer.busy); XCTAssertTrue(studio.draftPhotos.isEmpty)
        XCTAssertTrue(importer.failure?.contains("four photos") == true)
    }

    func testPDFPageCanBeAppendedThroughTheSameImportPath() async throws {
        let url = try folder().appendingPathComponent("page.pdf")
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 400))
        try renderer.pdfData { context in
            context.beginPage()
            ("A source page" as NSString).draw(at: CGPoint(x: 20, y: 20), withAttributes: [.font: UIFont.systemFont(ofSize: 20)])
        }.write(to: url)
        let imported = try await ChatPhotoImport.source(url, pdfPage: 0)
        XCTAssertEqual(imported.count, 1); try assertJPEG(try XCTUnwrap(imported.first))
        let studio = try studio(); studio.draftPhotos = [Data([1])]
        try ChatPhotoImportTarget(studio: studio).append(imported, to: studio)
        XCTAssertEqual(studio.draftPhotos.count, 2); XCTAssertEqual(studio.draftPhotos.first, Data([1]))
    }

    func testAppendingFourPhotosPreservesTextAndOriginalFileAndRejectsFifth() throws {
        let studio = try studio()
        studio.draft = "My question"
        studio.uploadDraft = UploadContent(name: "notes.txt", mime: "text/plain", data: Data([8]))
        studio.draftPhotos = [Data([1])]
        try ChatPhotoImportTarget(studio: studio).append([Data([2]), Data([3]), Data([4])], to: studio)
        XCTAssertEqual(studio.draftPhotos, [Data([1]), Data([2]), Data([3]), Data([4])])
        XCTAssertEqual(studio.draft, "My question"); XCTAssertEqual(studio.uploadDraft?.data, Data([8]))
        XCTAssertThrowsError(try ChatPhotoImportTarget(studio: studio).append([Data([5])], to: studio))
        XCTAssertEqual(studio.draftPhotos.count, 4); XCTAssertTrue(studio.thread?.messages.isEmpty == true)
    }

    func testChangedDraftAttachmentsAndConversationRejectLateImports() throws {
        let studio = try studio()
        var target = try ChatPhotoImportTarget(studio: studio)
        studio.draft = "Programmatically replaced draft"
        XCTAssertThrowsError(try target.append([Data([1])], to: studio))
        target = try ChatPhotoImportTarget(studio: studio)
        studio.draftPhotos = [Data([2])]
        XCTAssertThrowsError(try target.append([Data([1])], to: studio))
        target = try ChatPhotoImportTarget(studio: studio)
        studio.uploadDraft = UploadContent(name: "changed", mime: "text/plain", data: Data([3]))
        XCTAssertThrowsError(try target.append([Data([1])], to: studio))
        target = try ChatPhotoImportTarget(studio: studio)
        studio.newChat()
        XCTAssertThrowsError(try target.append([Data([1])], to: studio))
        let locked = try self.studio(protected: true)
        XCTAssertThrowsError(try ChatPhotoImportTarget(studio: locked))
    }

    func testNewBlankComposerDoesNotAdoptOldPickerEvenOnSameRoute() throws {
        let studio = try studio()
        studio.newChat()
        let target = try ChatPhotoImportTarget(studio: studio)
        studio.requestNewChat()
        XCTAssertThrowsError(try target.append([Data([1])], to: studio))
        XCTAssertTrue(studio.draftPhotos.isEmpty)
    }

    func testChangedTabAndPrivacyEpochRejectLateImports() throws {
        let studio = try studio(protected: true)
        studio.newChat()
        var target = try ChatPhotoImportTarget(studio: studio)
        studio.tab = .images
        XCTAssertThrowsError(try target.append([Data([1])], to: studio))
        studio.tab = .chat
        target = try ChatPhotoImportTarget(studio: studio)
        studio.relockProjects()
        XCTAssertThrowsError(try target.append([Data([1])], to: studio))
        XCTAssertTrue(studio.draftPhotos.isEmpty)
    }

    func testReviewingPhotoNotesDoesNotSendOrReplaceAChangedDraft() throws {
        let studio = try studio(supportsImages: false)
        studio.draft = "Read this"
        studio.draftPhotos = [try ImagePrompt.prepare(image())]
        let review = try PhotoNotesTarget(studio: studio)
        studio.composerText += " page"
        XCTAssertThrowsError(try review.apply("First", to: studio, removePhotos: true))
        XCTAssertEqual(studio.draftPhotos.count, 1)
        let current = try PhotoNotesTarget(studio: studio)
        XCTAssertThrowsError(try current.apply(String(repeating: "a", count: 100_000), to: studio, removePhotos: true))
        XCTAssertEqual(studio.draftPhotos.count, 1)
        try current.apply("Invoice 42", to: studio, removePhotos: true)
        XCTAssertTrue(studio.draftPhotos.isEmpty)
        XCTAssertEqual(studio.draft, "Read this page\n\nInvoice 42")
        XCTAssertEqual(try studio.prepareReviewedSend().turns.last?.images, [])
        XCTAssertTrue(studio.thread?.messages.isEmpty == true)
    }

    func testOfflineCommandDoesNotUploadOrReplaceDraftPhotos() throws {
        let studio = try studio()
        studio.draftPhotos = [try ImagePrompt.prepare(image())]
        studio.draft = "/calc 4 * 6"
        XCTAssertFalse(studio.canSend)
        XCTAssertThrowsError(try studio.prepareReviewedSend())
        studio.send()
        let request = try XCTUnwrap(studio.offlineRequest)
        XCTAssertEqual(try request.command.run(), "24")
        XCTAssertNil(studio.working)
        XCTAssertEqual(studio.draftPhotos.count, 1)
        studio.composerText = "New question"
        XCTAssertFalse(request.replace(with: "24", in: studio))
        XCTAssertEqual(studio.draft, "New question")
    }

    func testOriginalPhotoCannotBypassImageCapabilityCheck() throws {
        let studio = try studio(supportsImages: false)
        let upload = UploadContent(name: "example.png", mime: "image/png", data: try image())
        studio.uploadDraft = upload
        XCTAssertThrowsError(try studio.prepareReviewedSend()) { error in
            XCTAssertTrue(error.localizedDescription.contains("does not accept images"))
        }
        XCTAssertEqual(studio.uploadDraft, upload)
        XCTAssertNil(studio.working)
    }

    func testTextOnlyModelRefusesPhotoWithoutLosingDraft() throws {
        let studio = try studio(supportsImages: false)
        studio.draft = "Describe this photo"
        let jpeg = try ImagePrompt.prepare(image())
        studio.draftPhotos = [jpeg]
        XCTAssertThrowsError(try studio.prepareReviewedSend()) { error in
            XCTAssertTrue(error.localizedDescription.contains("does not accept images"))
        }
        studio.send()
        XCTAssertNil(studio.working)
        XCTAssertTrue(studio.thread?.messages.isEmpty == true)
        XCTAssertEqual(studio.draft, "Describe this photo")
        XCTAssertEqual(studio.draftPhotos, [jpeg])
        studio.draftPhotos = []
        XCTAssertNoThrow(try studio.prepareReviewedSend())
    }

    func testPendingPhotoPreventsTextOnlySendUntilJPEGIsInRequest() async throws {
        let studio = try studio(), importer = ChatPhotoImporter(), gate = PhotoImportGate()
        let jpeg = try ImagePrompt.prepare(image())
        studio.draft = "Describe"
        importer.start(target: try ChatPhotoImportTarget(studio: studio), count: 1, studio: studio, load: {
            await gate.wait()
            return [jpeg]
        })
        studio.composerText += " this photo"
        XCTAssertFalse(studio.canSend)
        XCTAssertThrowsError(try studio.prepareReviewedSend())
        studio.send()
        XCTAssertTrue(studio.thread?.messages.isEmpty == true)
        XCTAssertEqual(studio.draft, "Describe this photo")
        await gate.release()
        await waitUntil { !importer.busy }
        XCTAssertTrue(studio.canSend)
        let review = try studio.prepareReviewedSend()
        let request = try Wire.chat(base: Endpoint.base(review.provider.base), key: "", model: review.model,
                                    messages: review.turns, stream: true)
        let body = try XCTUnwrap(request.httpBody)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let messages = try XCTUnwrap(json["messages"] as? [[String: Any]])
        let parts = try XCTUnwrap(messages.last?["content"] as? [[String: Any]])
        XCTAssertEqual(parts.first?["text"] as? String, "Describe this photo")
        XCTAssertEqual((parts.last?["image_url"] as? [String: String])?["url"], "data:image/jpeg;base64," + jpeg.base64EncodedString())
    }

    func testSendReviewCountsFrozenHistoryAndOriginalImagesExactlyOnce() throws {
        let studio = try studio()
        let jpeg = try ImagePrompt.prepare(image())
        let provider = try XCTUnwrap(studio.routeProvider)
        let original = UploadContent(name: "original.jpg", mime: "image/jpeg", data: jpeg)
        let file = UploadContent(name: "note.txt", mime: "text/plain", data: Data("note".utf8))
        func review(_ turns: [Turn]) -> Studio.ReviewedSend {
            Studio.ReviewedSend(provider: provider, model: "fixture/vision", threadID: nil, epoch: 0,
                                temporary: false, effort: nil, history: [], instructions: "", turns: turns)
        }
        let earlier = Turn(role: .user, content: "First", file: original)
        let draft = Turn(role: .user, content: "Next", images: [jpeg, jpeg])
        let frozen = review([earlier, draft])
        XCTAssertEqual(frozen.historyPhotos, 1)
        XCTAssertEqual(frozen.reviewAction, "Send 3 photos")
        XCTAssertEqual(frozen.reviewTitle(at: 1), "Your message")
        XCTAssertEqual(review([earlier]).reviewAction, "Send 1 photo")
        XCTAssertEqual(review([earlier, Turn(role: .user, content: "", file: file)]).reviewAction, "Send 2 attachments")
        XCTAssertEqual(review([Turn(role: .user, content: "Hi")]).reviewAction, "Send message")
    }

    func testCancelledImportCannotPublishAfterLoaderReturns() async throws {
        let studio = try studio(), importer = ChatPhotoImporter(), gate = PhotoImportGate()
        studio.draft = "Keep typing"
        let arrived = expectation(description: "Import started"), returned = expectation(description: "Import returned")
        importer.start(target: try ChatPhotoImportTarget(studio: studio), count: 1, studio: studio, load: {
            arrived.fulfill()
            await gate.wait()
            returned.fulfill()
            return [Data([1])]
        })
        await fulfillment(of: [arrived], timeout: 3)
        importer.cancel()
        XCTAssertTrue(studio.canSend)
        await gate.release()
        await fulfillment(of: [returned], timeout: 3)
        await Task.yield()
        XCTAssertTrue(studio.draftPhotos.isEmpty); XCTAssertFalse(importer.busy); XCTAssertNil(importer.failure)
    }

    func testGalleryReplacementPreservesOtherPhotosAndRejectsChangedSecondPhoto() throws {
        let studio = try studio(); studio.tab = .images
        studio.draftPhotos = [Data([1]), Data([2]), Data([3])]
        let old = try ImageStudioChatTarget(studio: studio)
        studio.draftPhotos[1] = Data([4])
        XCTAssertThrowsError(try old.attach(Data([5]), to: studio, confirmed: true))
        try ImageStudioChatTarget(studio: studio).attach(Data([5]), to: studio, confirmed: true)
        XCTAssertEqual(studio.draftPhotos, [Data([5]), Data([4]), Data([3])]); XCTAssertEqual(studio.tab, .chat)
    }

    func testSupersededImportCannotReplaceNewerBatch() async throws {
        let studio = try studio(), importer = ChatPhotoImporter(), gate = PhotoImportGate()
        let target = try ChatPhotoImportTarget(studio: studio)
        let arrived = expectation(description: "First import started"), returned = expectation(description: "First import returned")
        importer.start(target: target, count: 1, studio: studio, load: {
            arrived.fulfill()
            await gate.wait()
            returned.fulfill()
            return [Data([1])]
        })
        await fulfillment(of: [arrived], timeout: 3)
        importer.start(target: target, count: 1, studio: studio, load: { [Data([2])] })
        await waitUntil { !importer.busy }
        await gate.release()
        await fulfillment(of: [returned], timeout: 3)
        await Task.yield()
        XCTAssertEqual(studio.draftPhotos, [Data([2])]); XCTAssertNil(importer.failure)
    }

    func testLegacyPhotoInLaterSlotStillBlocksVoice() throws {
        let studio = try studio()
        studio.draftPhotos = [Data([1]), Data([2])]
        studio.draftPhotos.removeFirst()
        let destination = try XCTUnwrap(LiveVoiceDestination(studio))
        XCTAssertThrowsError(try LiveVoiceChat.checkReady(studio, for: destination))
    }

    func testCopyPhotoDraftPreservesOriginalAndDoesNotCarryChatHistory() throws {
        let disk = ShelfDisk(folder: try folder())
        var p = Provider(name: "Workspace", base: "https://fixture.invalid/v1")
        p.useManual("text")
        p.modelCapabilities = ["text": ModelCapabilities(supportsImages: false)]
        let project = UUID()
        let chat = ChatThread(instructions: "Original system prompt", project: project,
                              route: ChatRoute(providerID: p.id, providerName: p.name, model: "text"),
                              messages: [Entry(role: .user, text: "Original private question")])
        try disk.save(Library(providers: [p], chosen: p.id, threads: [chat], lastThread: chat.id))
        let studio = Studio(disk: disk, vault: MemoryVault(), client: FixtureService())
        let photo = try ImagePrompt.prepare(image())
        studio.draft = "Read the label"
        studio.draftPhotos = [photo]
        XCTAssertThrowsError(try studio.copyPhotoDraft(from: chat.id, provider: p.id, model: "text", manual: false))
        XCTAssertThrowsError(try studio.copyPhotoDraft(from: UUID(), provider: p.id, model: "vision", manual: true))
        XCTAssertEqual(studio.thread?.id, chat.id)
        try studio.copyPhotoDraft(from: chat.id, provider: p.id, model: "vision", manual: true)
        XCTAssertNotEqual(studio.thread?.id, chat.id)
        XCTAssertEqual(studio.thread?.project, project)
        XCTAssertNil(studio.working)
        XCTAssertEqual(studio.routeModel, "vision")
        XCTAssertEqual(studio.routeProvider?.selected, "text", "A one-off copy must not change the provider default")
        let review = try studio.prepareReviewedSend()
        XCTAssertTrue(review.history.isEmpty)
        XCTAssertFalse(review.instructions.contains("Original system prompt"))
        XCTAssertEqual(review.turns.last, Turn(role: .user, content: "Read the label", images: [photo]))
        let reopened = Studio(disk: disk, vault: MemoryVault(), client: FixtureService())
        XCTAssertEqual(reopened.draftPhotos, [photo])
        XCTAssertTrue(reopened.open(chat.id))
        XCTAssertEqual(reopened.draft, "Read the label")
        XCTAssertEqual(reopened.draftPhotos, [photo])
        XCTAssertEqual(reopened.thread?.messages, chat.messages)
        XCTAssertEqual(reopened.routeModel, "text")
    }

    func testUnmatchedProbeDoesNotLockOutAValidPhotoDraft() throws {
        let studio = try studio()
        let provider = try XCTUnwrap(studio.routeProvider)
        let model = try XCTUnwrap(provider.selected)
        studio.draftPhotos = [try ImagePrompt.prepare(image())]
        studio.recordVisionCheck(provider: provider.id, model: model, supported: false)
        XCTAssertNil(studio.routeProvider?.supportsImages(model))
        XCTAssertEqual(try studio.prepareReviewedSend().turns.last?.images, studio.draftPhotos)
        studio.recordVisionCheck(provider: provider.id, model: model, supported: true)
        studio.recordVisionCheck(provider: provider.id, model: model, supported: false)
        XCTAssertEqual(studio.routeProvider?.supportsImages(model), true)
        XCTAssertNil(studio.working)
    }

    func testOriginalImageTakesOneSlotButDocumentDoesNot() throws {
        let studio = try studio()
        studio.uploadDraft = UploadContent(name: "diagram.png", mime: "image/png", data: try image())
        studio.draftPhotos = [Data([1]), Data([2]), Data([3])]
        let target = try ChatPhotoImportTarget(studio: studio)
        XCTAssertEqual(target.remaining, 0)
        XCTAssertEqual(studio.availablePhotoSlots, 0)
        XCTAssertThrowsError(try target.append([Data([4])], to: studio))
        studio.uploadDraft = UploadContent(name: "words.txt", mime: "text/plain", data: Data("Notes".utf8))
        XCTAssertEqual(studio.availablePhotoSlots, 1)
        try ChatPhotoImportTarget(studio: studio).append([Data([4])], to: studio)
        XCTAssertEqual(studio.draftPhotos.count, 4)
    }

    func testDataOnlyPasteboardProviderAndBoundedTransfers() async throws {
        let raw = try image()
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: UTType.png.identifier, visibility: .all) { callback in
            callback(raw, nil)
            return nil
        }
        let pasted = try await ChatPhotoImport.pasted([provider])
        XCTAssertEqual(pasted, [try ImagePrompt.prepare(raw)])
        XCTAssertThrowsError(try ChatPhotoTransfer(Data()))
        XCTAssertThrowsError(try ChatPhotoTransfer(Data(count: ImageStudioMedia.photoLimit + 1)))
    }

    func testTransparentScreenshotGetsReadableWhiteMatte() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let raw = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 80), format: format).image { context in
            UIColor.black.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 80, height: 80))
        }.pngData()
        let jpeg = try ImagePrompt.prepare(XCTUnwrap(raw))
        let decoded = try XCTUnwrap(UIImage(data: jpeg)?.cgImage)
        var pixels = [UInt8](repeating: 0, count: 160 * 80)
        try pixels.withUnsafeMutableBytes { bytes in
            let bitmap = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: 160, height: 80,
                                                 bitsPerComponent: 8, bytesPerRow: 160,
                                                 space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
            bitmap.draw(decoded, in: CGRect(x: 0, y: 0, width: 160, height: 80))
        }
        XCTAssertLessThan(pixels[40 * 160 + 30], 15)
        XCTAssertGreaterThan(pixels[40 * 160 + 130], 240)
    }

    func testPreparationNormalizesWideGamutAndMultiFrameImagesToSRGBJPEG() throws {
        let p3 = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0, space: p3, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        ctx.setFillColor(red: 1, green: 0.2, blue: 0.1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        let p3PNG = NSMutableData()
        let pngDest = try XCTUnwrap(CGImageDestinationCreateWithData(p3PNG as CFMutableData, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(pngDest, try XCTUnwrap(ctx.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(pngDest))
        let preparedP3 = try ImagePrompt.prepare(p3PNG as Data)
        try assertJPEG(preparedP3)
        let p3Decoded = try XCTUnwrap(UIImage(data: preparedP3)?.cgImage)
        XCTAssertEqual(p3Decoded.bitsPerComponent, 8)
        XCTAssertEqual(p3Decoded.colorSpace?.name, CGColorSpace.sRGB)
        let gifData = NSMutableData()
        let gifDest = try XCTUnwrap(CGImageDestinationCreateWithData(gifData as CFMutableData, UTType.gif.identifier as CFString, 2, nil))
        let frameProps = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.1]] as CFDictionary
        CGImageDestinationAddImage(gifDest, try XCTUnwrap(UIImage(data: image(.systemRed))?.cgImage), frameProps)
        CGImageDestinationAddImage(gifDest, try XCTUnwrap(UIImage(data: image(.systemBlue))?.cgImage), frameProps)
        XCTAssertTrue(CGImageDestinationFinalize(gifDest))
        let preparedGIF = try ImagePrompt.prepare(gifData as Data)
        try assertJPEG(preparedGIF)
        XCTAssertTrue(preparedGIF.starts(with: [0xFF, 0xD8, 0xFF]))
    }

    // Synthetic 64x64 blue and white HEIC. Simulator HEVC encoding is not required.
    private func heic() throws -> Data {
        try XCTUnwrap(Data(base64Encoded: """
        AAAAHGZ0eXBoZWljAAAAAG1pZjFoZWljbWlhZgAAAVZtZXRhAAAAAAAAACFoZGxyAAAAAAAAAABwaWN0
        AAAAAAAAAAAAAAAAAAAAACJpbG9jAAAAAERAAAEAAQAAAAABegABAAAAAAAAADAAAAAjaWluZgAAAAAA
        AQAAABVpbmZlAgAAAAABAABodmMxAAAAAA5waXRtAAAAAAABAAAA1mlwcnAAAAC3aXBjbwAAAHhodmND
        AQNwAAAAkAAAAAAAHvAA/P34+AAADwNgAAEAGEABDAH//wNwAAADAJAAAAMAAAMAHroCQGEAAQArQgEB
        A3AAAAMAkAAAAwAAAwAeoCCBBZbqSSmubgIaDAgAAAMAyAAAAwAIQGIAAQAHRAHBcrAiQAAAABNjb2xy
        bmNseAABAA0ABoAAAAAUaXNwZQAAAAAAAABAAAAAQAAAABBwaXhpAAAAAAMICAgAAAAXaXBtYQAAAAAA
        AAABAAEEgQIDBAAAADhtZGF0AAAALCgBrwS4QxNFct/1sel1/+O1f//tKUk9S/2OUq//4Cwrf7mJVPYR
        Xt/zSv+A
        """, options: .ignoreUnknownCharacters))
    }

    func testNonWebRasterOriginalFileCountsAsPhotoSlot() throws {
        let studio = try studio(fileParts: true)
        studio.uploadDraft = UploadContent(name: "IMG_0001.HEIC", mime: "image/heic", data: try heic())
        let review = try studio.prepareReviewedSend()
        XCTAssertEqual(review.reviewAction, "Send 1 photo")
        let image = try XCTUnwrap(review.turns.last?.imageUpload)
        XCTAssertEqual(image.mime, "image/jpeg")
        try assertJPEG(image.data)
        studio.draftPhotos = [Data([1]), Data([2]), Data([3])]
        XCTAssertEqual(studio.availablePhotoSlots, 0)
        let target = try ChatPhotoImportTarget(studio: studio)
        XCTAssertEqual(target.remaining, 0)
        XCTAssertThrowsError(try target.append([Data([4])], to: studio))
    }

    func testMislabeledHEICUsesJPEGInReviewedSendAndFollowUpButKeepsOriginalOnDisk() async throws {
        let studio = try studio(fileParts: true)
        let original = UploadContent(name: "photo.jpg", mime: "image/jpeg", data: try heic())
        studio.uploadDraft = original
        studio.draft = "Describe"
        let review = try studio.prepareReviewedSend()
        let sent = try XCTUnwrap(review.turns.last?.imageUpload)
        try assertJPEG(sent.data)
        XCTAssertEqual(studio.uploadDraft, original)
        studio.send(reviewed: review)
        await waitUntil { studio.working == nil }
        let stored = try XCTUnwrap(studio.thread?.messages.first?.upload)
        XCTAssertEqual(try studio.disk.upload(stored).data, original.data)
        studio.draft = "What color?"
        let followUp = try studio.prepareReviewedSend()
        XCTAssertEqual(followUp.historyPhotos, 1)
        XCTAssertEqual(followUp.turns.first?.imageUpload, sent)
    }

    func testChangedInvalidImageCannotBeSentAsAnOlderTextOnlyReview() throws {
        let studio = try studio(fileParts: true)
        studio.draft = "Look at this"
        let review = try studio.prepareReviewedSend()
        let broken = UploadContent(name: "broken.heic", mime: "image/heic", data: Data([1, 2]))
        studio.uploadDraft = broken
        studio.send(reviewed: review)
        XCTAssertNil(studio.working)
        XCTAssertTrue(studio.thread?.messages.isEmpty == true)
        XCTAssertEqual(studio.uploadDraft, broken)
        XCTAssertEqual(studio.draft, "Look at this")
        XCTAssertThrowsError(try studio.prepareReviewedSend())
    }

    func testGenericStoredImageCannotBypassTextOnlyModelOnReplay() throws {
        let disk = ShelfDisk(folder: try folder())
        var provider = Provider(name: "Fixture", base: "https://fixture.invalid/v1")
        provider.useManual("text")
        provider.fileParts = true
        provider.modelCapabilities = ["text": ModelCapabilities(supportsImages: false)]
        let ref = StoredUpload(id: UUID(), name: "blob.bin", mime: "application/octet-stream")
        try image().write(to: disk.uploadURL(ref.id))
        let entry = Entry(role: .user, text: "Picture", upload: ref)
        let chat = ChatThread(route: .init(providerID: provider.id, providerName: provider.name, model: "text"), messages: [entry])
        try disk.save(Library(providers: [provider], chosen: provider.id, threads: [chat], lastThread: chat.id))
        let studio = Studio(disk: disk, vault: MemoryVault(), client: FixtureService())
        studio.draft = "Follow-up"
        XCTAssertThrowsError(try studio.prepareReviewedSend()) { error in
            XCTAssertTrue(error.localizedDescription.contains("does not accept images"))
        }
        studio.excludedTurnIDs.insert(entry.id)
        XCTAssertEqual(try studio.prepareReviewedSend().turns.count, 1)
    }

    func testDecoderRejectsUnsafeInputBeforeCallingFallback() throws {
        XCTAssertTrue(ImageStudioMedia.validPixelSize(width: 10_000, height: 5_000))
        XCTAssertFalse(ImageStudioMedia.validPixelSize(width: 10_001, height: 5_000))
        XCTAssertFalse(ImageStudioMedia.validPixelSize(width: 16_385, height: 1))
        XCTAssertFalse(ImageStudioMedia.validPixelSize(width: 400, height: 0))
        let truncated = Data(try image().prefix(24))
        XCTAssertThrowsError(try ImageStudioMedia.raster(truncated, maxSide: 128, allowMultiFrame: true) { _, _ in
            XCTFail("Invalid input must never reach the fallback renderer")
            throw ImageStudioError.invalidImage
        })
    }

    private func waitUntil(_ predicate: () -> Bool) async {
        let deadline = Date().addingTimeInterval(3)
        while !predicate(), Date() < deadline { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(predicate())
    }
}

private actor PhotoImportGate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var released = false
    func wait() async {
        if !released { await withCheckedContinuation { continuation = $0 } }
    }
    func release() { released = true; continuation?.resume(); continuation = nil }
}
