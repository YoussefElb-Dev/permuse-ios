import CoreGraphics
import Foundation
import ImageIO
import XCTest
import UniformTypeIdentifiers
import UIKit
@testable import Permuse

@MainActor final class VisionWorkflowTests: XCTestCase {
    func testImporterResizesJPEGAndStripsSourceMetadata() throws {
        let sourceURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("Permuse-Vision-Source-\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at:sourceURL) }

        let rendererFormat = UIGraphicsImageRendererFormat()
        rendererFormat.scale = 1
        let renderer = UIGraphicsImageRenderer(size:CGSize(width:2800,height:2100),format:rendererFormat)
        let sourceImage = renderer.image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x:0,y:0,width:2800,height:2100))
            UIColor.systemPink.setFill()
            context.fill(CGRect(x:350,y:300,width:1300,height:900))
        }
        let image = try XCTUnwrap(sourceImage.cgImage)
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(sourceURL as CFURL,UTType.jpeg.identifier as CFString,1,nil))
        let metadata: [CFString:Any] = [
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifDateTimeOriginal: "2001:02:03 04:05:06",
                kCGImagePropertyExifUserComment: "private test metadata"
            ],
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLatitude: 40.7128,
                kCGImagePropertyGPSLongitudeRef: "W",
                kCGImagePropertyGPSLongitude: -74.0060
            ]
        ]
        CGImageDestinationAddImage(destination,image,metadata as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))

        let inputData = try Data(contentsOf:sourceURL)
        let inputSource = try XCTUnwrap(CGImageSourceCreateWithData(inputData as CFData,nil))
        let inputProperties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(inputSource,0,nil) as? [CFString:Any])
        XCTAssertNotNil(inputProperties[kCGImagePropertyGPSDictionary])
        XCTAssertNotNil(inputProperties[kCGImagePropertyExifDictionary])

        let attachment = try PhotoAttachmentImporter.makeAttachment(from:sourceURL)

        XCTAssertEqual(attachment.mimeType,"image/jpeg")
        XCTAssertLessThanOrEqual(attachment.data.count,ImageAttachment.maxBytes)
        let outputSource = try XCTUnwrap(CGImageSourceCreateWithData(attachment.data as CFData,nil))
        let outputProperties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(outputSource,0,nil) as? [CFString:Any])
        let width = try XCTUnwrap(outputProperties[kCGImagePropertyPixelWidth] as? Int)
        let height = try XCTUnwrap(outputProperties[kCGImagePropertyPixelHeight] as? Int)
        XCTAssertLessThanOrEqual(max(width,height),2048)
        XCTAssertNil(outputProperties[kCGImagePropertyGPSDictionary])
        XCTAssertFalse(containsMetadataValue("2001:02:03 04:05:06", in:outputProperties))
        XCTAssertFalse(containsMetadataValue("private test metadata", in:outputProperties))
    }

    func testDraftImagesArePerThreadAndSentImagesSurviveReload() async throws {
        let disk = makeDisk()
        defer { try? FileManager.default.removeItem(at:disk.folder) }
        let recorder = VisionWorkflowRecorder(holdReplies:false)
        let vault = MemoryVault()
        let studio = Studio(disk:disk,vault:vault,client:VisionWorkflowClient(recorder:recorder))
        try await addProvider(to:studio)

        let firstImage = try image([0xff,0xd8,0xff])
        studio.draft = "First thread seed"
        try studio.addDraftImage(firstImage)
        studio.send()
        try await waitForRequestCount(1,recorder:recorder)
        try await waitUntil { studio.working == nil }
        let firstThreadID = try XCTUnwrap(studio.thread?.id)
        XCTAssertEqual(studio.thread?.messages.first?.images,[firstImage])

        studio.draft = "First thread draft"
        let firstDraftImage = try image([1,2,3])
        try studio.addDraftImage(firstDraftImage)
        studio.newChat()
        XCTAssertTrue(studio.draft.isEmpty)
        XCTAssertTrue(studio.draftImages.isEmpty)

        let secondImage = try image([5,6,7])
        studio.draft = ""
        try studio.addDraftImage(secondImage)
        studio.send()
        try await waitForRequestCount(2,recorder:recorder)
        try await waitUntil { studio.working == nil }
        let secondThreadID = try XCTUnwrap(studio.thread?.id)
        XCTAssertNotEqual(firstThreadID,secondThreadID)
        XCTAssertEqual(studio.thread?.messages.first?.images,[secondImage])

        studio.draft = "Second thread draft"
        let secondDraftImage = try image([9,10,11])
        try studio.addDraftImage(secondDraftImage)
        studio.open(firstThreadID)
        XCTAssertEqual(studio.draft,"First thread draft")
        XCTAssertEqual(studio.draftImages,[firstDraftImage])
        studio.open(secondThreadID)
        XCTAssertEqual(studio.draft,"Second thread draft")
        XCTAssertEqual(studio.draftImages,[secondDraftImage])

        let calls = await recorder.requests()
        XCTAssertEqual(calls.count,2)
        XCTAssertEqual(calls[0].first?.content,"First thread seed")
        XCTAssertEqual(calls[0].first?.images,[firstImage])
        XCTAssertEqual(calls[1].first?.images,[secondImage])
        XCTAssertEqual(calls[1].first?.content,"")

        let reloaded = Studio(disk:disk,vault:vault,client:VisionWorkflowClient(recorder:recorder))
        XCTAssertEqual(reloaded.library.threads.first(where:{$0.id == firstThreadID})?.messages.first?.images,[firstImage])
        XCTAssertEqual(reloaded.library.threads.first(where:{$0.id == secondThreadID})?.messages.first?.images,[secondImage])
    }

    func testStoppingVisionReplyKeepsPartialEntryStopped() async throws {
        let disk = makeDisk()
        defer { try? FileManager.default.removeItem(at:disk.folder) }
        let recorder = VisionWorkflowRecorder(holdReplies:true)
        let studio = Studio(disk:disk,vault:MemoryVault(),client:VisionWorkflowClient(recorder:recorder))
        try await addProvider(to:studio)
        studio.draft = "Describe this image"
        try studio.addDraftImage(image([0x20,0x80,0xe0]))
        studio.send()

        try await waitForRequestCount(1,recorder:recorder)
        try await waitUntil { studio.thread?.messages.last?.text == "Partial fixture reply" }
        studio.stop()

        XCTAssertNil(studio.working)
        XCTAssertEqual(studio.thread?.messages.last?.state,.stopped)
        XCTAssertEqual(studio.thread?.messages.last?.text,"Partial fixture reply")
        XCTAssertEqual(studio.thread?.messages.first?.images.first?.mimeType,"image/jpeg")
    }

    func testUnwritableLibraryKeepsComposerAndDoesNotSend() async throws {
        let disk = makeDisk()
        let blockedFile = FileManager.default.temporaryDirectory.appendingPathComponent("Permuse-Blocked-Library-\(UUID().uuidString)")
        let parkedFolder = FileManager.default.temporaryDirectory.appendingPathComponent("Permuse-Parked-Library-\(UUID().uuidString)",isDirectory:true)
        defer {
            try? FileManager.default.removeItem(at:blockedFile)
            try? FileManager.default.removeItem(at:disk.folder)
            try? FileManager.default.removeItem(at:parkedFolder)
        }
        let recorder = VisionWorkflowRecorder(holdReplies:false)
        let studio = Studio(disk:disk,vault:MemoryVault(),client:VisionWorkflowClient(recorder:recorder))
        _ = try studio.saveProvider(existing:nil,name:"Vision fixture",base:"https://vision.test/v1",key:nil,manual:"vision/model",stream:true)
        try await waitUntil { studio.scanning.isEmpty }
        let pendingImage = try image([0xd0,0x50,0x20])
        studio.draft = "Keep this unsent"
        try studio.addDraftImage(pendingImage)

        try FileManager.default.moveItem(at:disk.folder,to:parkedFolder)
        try Data("unwritable parent".utf8).write(to:blockedFile)
        try FileManager.default.moveItem(at:blockedFile,to:disk.folder)

        studio.send()

        XCTAssertEqual(studio.draft,"Keep this unsent")
        XCTAssertEqual(studio.draftImages,[pendingImage])
        XCTAssertNil(studio.working)
        XCTAssertTrue(studio.library.threads.isEmpty)
        XCTAssertNotNil(studio.notice)
        XCTAssertFalse(studio.notice?.contains(disk.folder.path) ?? true)
        let requestCount = await recorder.requestCount()
        XCTAssertEqual(requestCount,0)
    }

    func testOversizedContextKeepsExistingThreadAndDraftUnchanged() async throws {
        let disk = makeDisk()
        defer { try? FileManager.default.removeItem(at:disk.folder) }
        let providerID = UUID()
        let provider = Provider(id:providerID,name:"Vision fixture",base:"https://vision.test/v1",
                               discovered:["vision/model"],selected:"vision/model")
        let priorEntry = Entry(role:.user,text:String(repeating:"x",count:Wire.maxRequestBytes + 1))
        let thread = ChatThread(route:ChatRoute(providerID:providerID,providerName:provider.name,model:"vision/model"),
                                title:"Existing transcript",messages:[priorEntry])
        let seeded = Library(providers:[provider],chosen:providerID,threads:[thread],lastThread:thread.id)
        try FileManager.default.createDirectory(at:disk.folder,withIntermediateDirectories:true)
        try JSONEncoder().encode(seeded).write(to:disk.file)
        let recorder = VisionWorkflowRecorder(holdReplies:false)
        let studio = Studio(disk:disk,vault:MemoryVault(),client:VisionWorkflowClient(recorder:recorder))
        studio.draft = "Keep this draft after preflight rejection"

        studio.send()

        XCTAssertEqual(studio.draft,"Keep this draft after preflight rejection")
        let current = try XCTUnwrap(studio.thread)
        XCTAssertEqual(current.id,thread.id)
        XCTAssertEqual(current.messages,[priorEntry])
        XCTAssertNotNil(studio.notice)
        let requestCount = await recorder.requestCount()
        XCTAssertEqual(requestCount,0)
    }

    func testProviderMutationsRollBackWhenLibraryCannotBeSaved() async throws {
        let disk = makeDisk()
        let parkedFolder = FileManager.default.temporaryDirectory.appendingPathComponent("Permuse-Parked-Providers-" + UUID().uuidString,isDirectory:true)
        defer {
            try? FileManager.default.removeItem(at:disk.folder)
            try? FileManager.default.removeItem(at:parkedFolder)
        }
        let vault = MemoryVault()
        let studio = Studio(disk:disk,vault:vault,client:VisionWorkflowClient(recorder:VisionWorkflowRecorder(holdReplies:false)))
        let originalID = try studio.saveProvider(existing:nil,name:"Original",base:"https://original.test/v1",key:"old-key",manual:"original/model",stream:true)
        try await waitUntil { studio.scanning.isEmpty }
        let original = try XCTUnwrap(studio.provider(originalID))

        try blockLibraryFolder(disk,parkedAt:parkedFolder)

        XCTAssertThrowsError(try studio.saveProvider(existing:nil,name:"New",base:"https://new.test/v1",key:"new-key",manual:"new/model",stream:true))
        XCTAssertEqual(studio.library.providers,[original])
        XCTAssertEqual(vault.values[originalID],"old-key")
        XCTAssertFalse(vault.values.values.contains("new-key"))

        XCTAssertThrowsError(try studio.saveProvider(existing:originalID,name:"Edited",base:original.base,key:"replacement-key",manual:"edited/model",stream:false))
        XCTAssertEqual(studio.provider(originalID),original)
        XCTAssertEqual(vault.values[originalID],"old-key")

        XCTAssertThrowsError(try studio.deleteProvider(originalID))
        XCTAssertEqual(studio.provider(originalID),original)
        XCTAssertEqual(vault.values[originalID],"old-key")
    }

    func testModelAndProviderChoicesRollBackOnPersistenceFailure() async throws {
        let disk = makeDisk()
        let parkedFolder = FileManager.default.temporaryDirectory.appendingPathComponent("Permuse-Parked-Choices-" + UUID().uuidString,isDirectory:true)
        defer {
            try? FileManager.default.removeItem(at:disk.folder)
            try? FileManager.default.removeItem(at:parkedFolder)
        }
        let studio = Studio(disk:disk,vault:MemoryVault(),client:VisionWorkflowClient(recorder:VisionWorkflowRecorder(holdReplies:false)))
        let firstID = try studio.saveProvider(existing:nil,name:"First",base:"https://first.test/v1",key:nil,manual:"first/model",stream:true)
        let secondID = try studio.saveProvider(existing:nil,name:"Second",base:"https://second.test/v1",key:nil,manual:"second/model",stream:true)
        try await waitUntil { studio.scanning.isEmpty }
        XCTAssertEqual(studio.library.chosen,firstID)
        try blockLibraryFolder(disk,parkedAt:parkedFolder)

        XCTAssertThrowsError(try studio.useModel("first/alternate",provider:firstID,manual:true))
        XCTAssertEqual(studio.provider(firstID)?.selected,"first/model")
        XCTAssertEqual(studio.library.chosen,firstID)

        studio.useProvider(secondID)
        XCTAssertEqual(studio.library.chosen,firstID)
    }

    func testLibraryReadFailureStaysLockedAndDoesNotAttemptRecoveryOrSend() async throws {
        let disk = makeDisk()
        defer { try? FileManager.default.removeItem(at:disk.folder) }
        try FileManager.default.createDirectory(at:disk.file,withIntermediateDirectories:true)
        let recorder = VisionWorkflowRecorder(holdReplies:false)
        let studio = Studio(disk:disk,vault:MemoryVault(),client:VisionWorkflowClient(recorder:recorder))
        studio.draft = "Keep while locked"

        XCTAssertTrue(studio.locked)
        XCTAssertFalse(studio.recoveryNeeded)
        studio.send()
        studio.reload()
        XCTAssertEqual(studio.draft,"Keep while locked")
        XCTAssertTrue(FileManager.default.fileExists(atPath:disk.file.path))
        XCTAssertTrue(studio.locked)
        XCTAssertFalse(studio.recoveryNeeded)
        XCTAssertFalse(FileManager.default.fileExists(atPath:disk.folder.appendingPathComponent("Recovery").path))
        let requestCount = await recorder.requestCount()
        XCTAssertEqual(requestCount,0)
    }

    func testPreservationReadFailureKeepsCorruptSourceAndRecoveryState() async throws {
        let disk = makeDisk()
        let parkedFolder = FileManager.default.temporaryDirectory.appendingPathComponent("Permuse-Parked-Corrupt-\(UUID().uuidString)",isDirectory:true)
        defer {
            try? FileManager.default.removeItem(at:disk.folder)
            try? FileManager.default.removeItem(at:parkedFolder)
        }
        try FileManager.default.createDirectory(at:disk.folder,withIntermediateDirectories:true)
        let corruptBytes = Data("{invalid".utf8)
        try corruptBytes.write(to:disk.file)
        let recorder = VisionWorkflowRecorder(holdReplies:false)
        let studio = Studio(disk:disk,vault:MemoryVault(),client:VisionWorkflowClient(recorder:recorder))
        XCTAssertTrue(studio.recoveryNeeded)

        try FileManager.default.moveItem(at:disk.folder,to:parkedFolder)
        try FileManager.default.createDirectory(at:disk.folder,withIntermediateDirectories:true)
        studio.recoverCorruptLibrary()

        XCTAssertTrue(studio.recoveryNeeded)
        XCTAssertFalse(studio.locked)
        XCTAssertFalse(FileManager.default.fileExists(atPath:disk.file.path))
        XCTAssertEqual(try Data(contentsOf:parkedFolder.appendingPathComponent("Library-v1.json")),corruptBytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath:disk.folder.appendingPathComponent("Recovery").path))
        XCTAssertNotNil(studio.notice)
        let requestCount = await recorder.requestCount()
        XCTAssertEqual(requestCount,0)
    }

    private func makeDisk() -> ShelfDisk {
        ShelfDisk(folder:FileManager.default.temporaryDirectory.appendingPathComponent("Permuse-Vision-Test-\(UUID().uuidString)",isDirectory:true))
    }

    private func blockLibraryFolder(_ disk:ShelfDisk,parkedAt parkedFolder:URL) throws {
        let blockedFile = FileManager.default.temporaryDirectory.appendingPathComponent("Permuse-Blocked-Parent-(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at:blockedFile) }
        try FileManager.default.moveItem(at:disk.folder,to:parkedFolder)
        try Data("blocked library parent".utf8).write(to:blockedFile)
        try FileManager.default.moveItem(at:blockedFile,to:disk.folder)
    }

    private func containsMetadataValue(_ expected:String,in value:Any) -> Bool {
        if let string = value as? String { return string == expected }
        if let dictionary = value as? [CFString:Any] {
            return dictionary.values.contains { containsMetadataValue(expected,in:$0) }
        }
        if let dictionary = value as? [String:Any] {
            return dictionary.values.contains { containsMetadataValue(expected,in:$0) }
        }
        if let array = value as? [Any] { return array.contains { containsMetadataValue(expected,in:$0) } }
        return false
    }

    private func image(_ rgb:[UInt8]) throws -> ImageAttachment {
        let color = UIColor(red:CGFloat(rgb[0])/255,green:CGFloat(rgb[1])/255,blue:CGFloat(rgb[2])/255,alpha:1)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size:CGSize(width:8,height:8),format:format)
        let source = renderer.image { context in color.setFill(); context.fill(CGRect(x:0,y:0,width:8,height:8)) }
        let data = try XCTUnwrap(source.jpegData(compressionQuality:0.9))
        return ImageAttachment(data:data,mimeType:"image/jpeg")
    }

    private func addProvider(to studio:Studio) async throws {
        _ = try studio.saveProvider(existing:nil,name:"Vision fixture",base:"https://vision.test/v1",key:nil,manual:"vision/model",stream:true)
        try await waitUntil { studio.scanning.isEmpty }
    }

    private func waitForRequestCount(_ expected:Int,recorder:VisionWorkflowRecorder) async throws {
        try await waitUntil { await recorder.requestCount() >= expected }
    }

    private func waitUntil(_ condition:@MainActor () async -> Bool) async throws {
        for _ in 0..<200 {
            if await condition() { return }
            try await Task.sleep(for:.milliseconds(10))
        }
        XCTFail("The expected asynchronous state was not reached.")
    }
}

private struct VisionWorkflowClient: PortalServing {
    let recorder: VisionWorkflowRecorder

    func discover(base:URL,key:String) async throws -> [String] { ["vision/model"] }

    func reply(base:URL,key:String,model:String,context:[Turn],stream:Bool,receive:@escaping @Sendable (String) async -> Void) async throws {
        try await recorder.respond(context:context,receive:receive)
    }
}

private actor VisionWorkflowRecorder {
    private let holdReplies:Bool
    private var recordedRequests:[[Turn]] = []

    init(holdReplies:Bool) { self.holdReplies = holdReplies }

    func requestCount() -> Int { recordedRequests.count }
    func requests() -> [[Turn]] { recordedRequests }

    func respond(context:[Turn],receive:@Sendable (String) async -> Void) async throws {
        recordedRequests.append(context)
        await receive("Partial fixture reply")
        if holdReplies {
            try await Task.sleep(for:.seconds(30))
        } else {
            await receive("Fixture reply complete")
        }
    }
}
