import CoreTransferable
import Foundation
import ImageIO
import PhotosUI
import PDFKit
import SwiftUI
import UniformTypeIdentifiers
import UIKit

enum ImagePrompt {
    static let maxPhotos = 4
    static let maxBytes = 1_000_000
    static let maxSide = 2048

    static func remaining(photos: Int, file: UploadContent?) -> Int {
        let isImage = file.map { UploadContent.imageType(mime: $0.mime, data: $0.data, filename: $0.name) != nil || UploadContent.looksLikeRasterImage(mime: $0.mime, filename: $0.name) } ?? false
        return max(0, maxPhotos - photos - (isImage ? 1 : 0))
    }

    static func prepare(_ data: Data) throws -> Data {
        var side = maxSide
        while side >= 256 {
            let rasterized: CGImage
            if let cg = try? ImageStudioMedia.raster(data, maxSide: side, allowMultiFrame: true) {
                rasterized = try toSRGB8(cg, maxSide: side)
            } else {
                rasterized = try fallbackCGImage(data, maxSide: side)
            }
            for quality in [0.88, 0.78, 0.67, 0.55] {
                try Task.checkCancellation()
                let output = NSMutableData()
                guard let destination = CGImageDestinationCreateWithData(output as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
                    throw LocalFailure("This photo could not be prepared.")
                }
                CGImageDestinationAddImage(destination, rasterized, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
                if CGImageDestinationFinalize(destination), output.length > 0, output.length <= maxBytes,
                   (output as Data).starts(with: [0xFF, 0xD8, 0xFF]) {
                    return output as Data
                }
            }
            side = side * 3 / 4
        }
        throw LocalFailure("Choose a smaller still image. Photos must fit in 1 MB each.")
    }

    private static func fallbackCGImage(_ data: Data, maxSide: Int) throws -> CGImage {
        guard !data.isEmpty, data.count <= ImageStudioMedia.photoLimit else { throw ImageStudioError.tooLarge }
        guard let ui = UIImage(data: data), ui.size.width > 0, ui.size.height > 0,
              ui.size.width * ui.scale <= 16_384, ui.size.height * ui.scale <= 16_384 else {
            throw ImageStudioError.invalidImage
        }
        let pxW = ui.size.width * ui.scale, pxH = ui.size.height * ui.scale
        let ratio = min(1, CGFloat(maxSide) / max(pxW, pxH))
        let target = CGSize(width: max(1, (pxW * ratio).rounded()), height: max(1, (pxH * ratio).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1; format.opaque = true; format.preferredRange = .standard
        let rendered = UIGraphicsImageRenderer(size: target, format: format).image { context in
            UIColor.white.setFill(); context.fill(CGRect(origin: .zero, size: target))
            ui.draw(in: CGRect(origin: .zero, size: target))
        }
        guard let cg = rendered.cgImage else { throw ImageStudioError.invalidImage }
        return try toSRGB8(cg, maxSide: maxSide)
    }

    /// Always produce 8-bit sRGB opaque pixels so Display P3, 10-bit HDR, 16-bit PNG,
    /// CMYK, grayscale, and transparent screenshots encode as universal baseline JPEGs.
    private static func toSRGB8(_ image: CGImage, maxSide: Int) throws -> CGImage {
        let largest = max(image.width, image.height)
        guard largest > 0 else { throw ImageStudioError.invalidImage }
        let ratio = min(1, CGFloat(maxSide) / CGFloat(largest))
        let width = max(1, Int((CGFloat(image.width) * ratio).rounded()))
        let height = max(1, Int((CGFloat(image.height) * ratio).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw ImageStudioError.invalidImage }
        context.interpolationQuality = .high
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(bounds)
        context.draw(image, in: bounds)
        guard let result = context.makeImage() else { throw ImageStudioError.invalidImage }
        return result
    }
}

/// Some Photos providers only vend a data representation. Prefer a bounded file
/// read, accept either representation, and never create an intermediate PNG.
struct ChatPhotoTransfer: Transferable {
    let bytes: Data

    init(_ bytes: Data) throws {
        guard !bytes.isEmpty else { throw ImageStudioError.invalidImage }
        guard bytes.count <= ImageStudioMedia.photoLimit else { throw ImageStudioError.tooLarge }
        self.bytes = bytes
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            try ChatPhotoTransfer(ImageStudioMedia.read(received.file, limit: ImageStudioMedia.photoLimit))
        }
        DataRepresentation(importedContentType: .image) { data in
            try ChatPhotoTransfer(data)
        }
    }
}

extension Studio {
    var availablePhotoSlots: Int { ImagePrompt.remaining(photos: draftPhotos.count, file: uploadDraft) }
}

/// Pin imports to the draft and attachments that were visible when the picker opened.
@MainActor struct ChatPhotoImportTarget: Equatable {
    private let thread: UUID?
    private let epoch: Int
    private let provider: UUID?
    private let model: String?
    private let tab: Studio.Tab
    private let owner: ObjectIdentifier
    private let session: UUID
    private let photos: [Data]
    private let file: UploadContent?
    private let lastEntry: UUID?
    var remaining: Int { ImagePrompt.remaining(photos: photos.count, file: file) }

    init(studio: Studio) throws {
        guard !studio.locked, studio.library.lastThread == studio.thread?.id else {
            throw LocalFailure("Open an unlocked conversation before attaching photos.")
        }
        thread = studio.library.lastThread; epoch = studio.privacyEpoch
        provider = studio.routeProvider?.id; model = studio.routeModel; tab = studio.tab
        owner = ObjectIdentifier(studio); session = studio.draftSession
        photos = studio.draftPhotos; file = studio.uploadDraft
        // Finishing a streaming reply doesn't change the destination draft.
        lastEntry = studio.thread?.messages.last?.id
    }

    func append(_ imported: [Data], to studio: Studio) throws {
        try Task.checkCancellation()
        guard try Self(studio: studio) == self else {
            throw LocalFailure("The conversation or draft changed. Choose your photos again.")
        }
        guard !imported.isEmpty, imported.count <= remaining else {
            throw LocalFailure("Attach up to four photos. Remove a photo before adding more.")
        }
        studio.draftPhotos = photos + imported
    }
}

enum ChatPhotoImport {
    // These async functions run decoding and file reads outside the main actor.
    static func pasted(_ providers: [NSItemProvider]) async throws -> [Data] {
        try validateCount(providers.count)
        var prepared: [Data] = []
        for provider in providers {
            try Task.checkCancellation()
            let identifier = provider.registeredTypeIdentifiers.first {
                UTType($0)?.conforms(to: .image) == true
            } ?? UTType.image.identifier
            let fileData: Data? = try await withCheckedThrowingContinuation { continuation in
                provider.loadFileRepresentation(forTypeIdentifier: identifier) { url, error in
                    // File access ends when this callback returns. Don't try
                    // the data route if reading a supplied file failed validation.
                    guard let url else {
                        if let error, isPickerCancellation(error) { continuation.resume(throwing: error) }
                        else { continuation.resume(returning: nil) }
                        return
                    }
                    continuation.resume(with: Result {
                        try ImageStudioMedia.read(url, limit: ImageStudioMedia.photoLimit)
                    })
                }
            }
            try Task.checkCancellation()
            let data: Data
            if let fileData { data = fileData }
            else {
                data = try await withCheckedThrowingContinuation { continuation in
                    provider.loadDataRepresentation(forTypeIdentifier: identifier) { bytes, _ in
                        guard let bytes else {
                            continuation.resume(throwing: LocalFailure("Copy a screenshot or still image first."))
                            return
                        }
                        continuation.resume(with: Result { try ChatPhotoTransfer(bytes).bytes })
                    }
                }
            }
            prepared.append(try ImagePrompt.prepare(data))
        }
        return prepared
    }

    static func photos(_ items: [PhotosPickerItem]) async throws -> [Data] {
        try validateCount(items.count)
        var result: [Data] = []
        for item in items {
            try Task.checkCancellation()
            var raw: Data?
            do {
                raw = try await item.loadTransferable(type: ChatPhotoTransfer.self)?.bytes
            } catch {
                if isPickerCancellation(error) { throw error }
            }
            if raw == nil {
                do {
                    raw = try await item.loadTransferable(type: Data.self)
                } catch {
                    if isPickerCancellation(error) { throw error }
                }
            }
            guard let bytes = raw, !bytes.isEmpty else {
                throw LocalFailure("A selected photo is unavailable. Choose it again after it downloads.")
            }
            result.append(try ImagePrompt.prepare(bytes))
        }
        try Task.checkCancellation()
        return result
    }

    static func files(_ urls: [URL]) async throws -> [Data] {
        try validateCount(urls.count)
        var result: [Data] = []
        for url in urls {
            try Task.checkCancellation()
            let data = try ImageStudioMedia.read(url, limit: ImageStudioMedia.photoLimit)
            result.append(try ImagePrompt.prepare(data))
        }
        try Task.checkCancellation()
        return result
    }

    static func source(_ url: URL, pdfPage: Int?) async throws -> [Data] {
        try Task.checkCancellation()
        let data: Data
        if let pdfPage {
            guard let pdf = PDFDocument(url: url), let page = pdf.page(at: pdfPage),
                  let jpeg = page.thumbnail(of: CGSize(width: 2048, height: 2048), for: .mediaBox).jpegData(compressionQuality: 0.82) else {
                throw LocalFailure("The PDF page could not be opened.")
            }
            data = jpeg
        } else { data = try ImageStudioMedia.read(url, limit: ImageStudioMedia.photoLimit) }
        return [try ImagePrompt.prepare(data)]
    }

    static func isPickerCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? CocoaError)?.code == .userCancelled ||
        (error as? URLError)?.code == .cancelled
    }

    private static func validateCount(_ count: Int) throws {
        guard (1...ImagePrompt.maxPhotos).contains(count) else { throw LocalFailure("Choose one to four photos.") }
    }
}

@MainActor final class ChatPhotoImporter: ObservableObject {
    @Published private(set) var busy = false
    @Published private(set) var failure: String?
    private var task: Task<Void, Never>?
    private var generation = UUID()
    private weak var destination: Studio?

    func start(target: ChatPhotoImportTarget, count: Int, studio: Studio,
               load: @escaping () async throws -> [Data], finished: @escaping () -> Void = {}) {
        cancel()
        guard count > 0, count <= target.remaining else {
            failure = "Attach up to four photos. Remove a photo before adding more."
            return
        }
        let token = generation
        // Register before yielding so even a keyboard send waits for the selected photos.
        destination = studio
        studio.pendingPhotoImports.insert(token)
        busy = true; failure = nil
        task = Task {
            defer { if generation == token { finish() } }
            do {
                let photos = try await load()
                try Task.checkCancellation()
                guard generation == token else { return }
                guard photos.count == count else { throw LocalFailure("Not all selected photos were available. Please choose again.") }
                try target.append(photos, to: studio)
                finished()
            } catch {
                if !Task.isCancelled, generation == token, !ChatPhotoImport.isPickerCancellation(error) {
                    failure = error.localizedDescription
                }
            }
        }
    }

    func files(_ urls: [URL], target: ChatPhotoImportTarget, studio: Studio, finished: @escaping () -> Void = {}) {
        // Keep picker access alive across the asynchronous read.
        let scoped = urls.filter { $0.startAccessingSecurityScopedResource() }
        guard !urls.isEmpty, urls.count <= target.remaining else {
            cancel()
            scoped.forEach { $0.stopAccessingSecurityScopedResource() }
            failure = "Attach up to four photos. Remove a photo before adding more."
            return
        }
        start(target: target, count: urls.count, studio: studio, load: {
            defer { scoped.forEach { $0.stopAccessingSecurityScopedResource() } }
            return try await ChatPhotoImport.files(urls)
        }, finished: finished)
    }

    func cancel() {
        task?.cancel()
        finish()
        generation = UUID()
    }

    private func finish() {
        destination?.pendingPhotoImports.remove(generation)
        destination = nil; task = nil; busy = false
    }

    func clearFailure() { failure = nil }
    func showFailure(_ message: String) { failure = message }
}

struct ChatPhotoImportButtons: View {
    @EnvironmentObject private var studio: Studio
    @Environment(\.scenePhase) private var phase
    @StateObject private var importer = ChatPhotoImporter()
    @State private var photos: [PhotosPickerItem] = []
    @State private var pickingPhotos = false
    @State private var pickingFiles = false
    @State private var takingPhoto = false
    @State private var target: ChatPhotoImportTarget?
    private let finished: () -> Void
    var inline = false

    init(finished: @escaping () -> Void = {}, inline: Bool = false) {
        self.finished = finished
        self.inline = inline
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if importer.busy {
                Button { importer.cancel() } label: {
                    if inline {
                        ZStack {
                            ProgressView().controlSize(.regular)
                            Image(systemName: "stop.fill").font(.system(size: 7))
                        }.frame(width: 44, height: 44).contentShape(Rectangle())
                    } else { Label("Cancel photo import", systemImage: "stop.circle") }
                }.accessibilityLabel("Cancel photo import")
            } else if inline {
                Menu {
                    Button { choose(files: false) } label: {
                        Label("Photos", systemImage: "photo.on.rectangle")
                    }
                    Button { takingPhoto = true } label: {
                        Label("Take a photo", systemImage: "camera")
                    }
                    Button { choose(files: true) } label: {
                        Label("Files", systemImage: "folder")
                    }
                    pasteButton
                } label: { ComposerGlyph(name: "photo") }
                .accessibilityLabel("Attach photo")
                .accessibilityValue("\(studio.availablePhotoSlots) slots available")
                .accessibilityIdentifier("chat-photo-menu")
                .disabled(cannotAdd)
            } else {
                Group {
                    Button { choose(files: false) } label: {
                        Label("Attach photos", systemImage: "photo.on.rectangle")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }.accessibilityIdentifier("attach-photos")
                    Button { choose(files: true) } label: {
                        Label("Attach photos from Files", systemImage: "folder")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }.accessibilityIdentifier("attach-photo-files")
                    pasteButton.frame(minHeight: 44, alignment: .leading)
                }.disabled(cannotAdd)
            }
        }
        .buttonStyle(.borderless)
        .sheet(isPresented: $takingPhoto) {
            NavigationStack { MediaCaptureTools(startWithCamera: true) { takingPhoto = false } }
                .environmentObject(studio)
        }
        .photosPicker(isPresented: $pickingPhotos, selection: $photos, maxSelectionCount: max(1, studio.availablePhotoSlots),
                      selectionBehavior: .ordered, matching: .images, preferredItemEncoding: .compatible)
        .fileImporter(isPresented: $pickingFiles, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
            guard phase != .background, let target else { return }
            switch result {
            case .success(let urls): importer.files(urls, target: target, studio: studio, finished: finished)
            case .failure(let error) where ChatPhotoImport.isPickerCancellation(error):
                importer.clearFailure()
            case .failure(let error): importer.showFailure(error.localizedDescription)
            }
        }
        .onChange(of: photos) { _, items in
            guard !items.isEmpty, phase != .background else { return }
            let destination = target ?? (try? ChatPhotoImportTarget(studio: studio))
            guard let destination else {
                importer.showFailure("Open an unlocked conversation before attaching photos.")
                return
            }
            importer.start(target: destination, count: items.count, studio: studio, load: { try await ChatPhotoImport.photos(items) }, finished: finished)
        }
        .onChange(of: phase) { _, phase in if phase == .background { invalidate() } }
        .onChange(of: studio.privacyEpoch) { _, _ in invalidate() }
        .onChange(of: studio.draftSession) { _, _ in
            if !pickingPhotos && !pickingFiles && !takingPhoto && !importer.busy { invalidate() }
        }
        .onChange(of: studio.library.lastThread) { _, _ in invalidate() }
        .onDisappear { if !pickingPhotos && !pickingFiles && !takingPhoto { invalidate() } }
        .alert("Photo import", isPresented: Binding(get: { importer.failure != nil }, set: { if !$0 { importer.clearFailure() } })) {
            Button("OK") { importer.clearFailure() }
        } message: { Text(importer.failure ?? "") }
    }

    private var cannotAdd: Bool {
        studio.availablePhotoSlots == 0 || !studio.pendingPhotoImports.isEmpty || studio.locked
    }

    private var pasteButton: some View {
        Button {
            do {
                guard phase == .active else { return }
                let destination = try ChatPhotoImportTarget(studio: studio)
                // Never inspect the pasteboard until the user explicitly chooses Paste.
                let images = UIPasteboard.general.itemProviders.filter {
                    $0.hasItemConformingToTypeIdentifier(UTType.image.identifier)
                }
                guard !images.isEmpty else { throw LocalFailure("Copy a screenshot or still image first.") }
                importer.start(target: destination, count: images.count, studio: studio,
                               load: { try await ChatPhotoImport.pasted(images) }, finished: finished)
            } catch { importer.showFailure(error.localizedDescription) }
        } label: { Label("Paste screenshot", systemImage: "doc.on.clipboard") }
        .accessibilityIdentifier("paste-screenshot")
    }

    private func choose(files: Bool) {
        do {
            target = try ChatPhotoImportTarget(studio: studio)
            photos = []
            if files { pickingFiles = true } else { pickingPhotos = true }
        } catch { importer.showFailure(error.localizedDescription) }
    }

    private func invalidate() {
        importer.cancel(); target = nil; photos = []; pickingPhotos = false; pickingFiles = false; takingPhoto = false
    }
}
