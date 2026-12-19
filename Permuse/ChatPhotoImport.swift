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

    static func prepare(_ data: Data) throws -> Data {
        var side = maxSide
        while side >= 256 {
            let image = try ImageStudioMedia.raster(data, maxSide: side)
            for quality in [0.82, 0.68, 0.5, 0.35, 0.2] {
                try Task.checkCancellation()
                let output = NSMutableData()
                guard let destination = CGImageDestinationCreateWithData(output as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
                    throw LocalFailure("This photo could not be prepared.")
                }
                CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
                if CGImageDestinationFinalize(destination), output.length <= maxBytes { return output as Data }
            }
            side /= 2
        }
        throw LocalFailure("Choose a smaller still image. Photos must fit in 1 MB each.")
    }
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
    private let working: UUID?
    private let preparing: Bool

    var remaining: Int { max(0, ImagePrompt.maxPhotos - photos.count) }

    init(studio: Studio) throws {
        guard !studio.locked, studio.library.lastThread == studio.thread?.id else {
            throw LocalFailure("Open an unlocked conversation before attaching photos.")
        }
        thread = studio.library.lastThread; epoch = studio.privacyEpoch
        provider = studio.routeProvider?.id; model = studio.routeModel; tab = studio.tab
        owner = ObjectIdentifier(studio); session = studio.draftSession
        photos = studio.draftPhotos; file = studio.uploadDraft
        lastEntry = studio.thread?.messages.last?.id; working = studio.working; preparing = studio.preparingBrief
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
            let data: Data = try await withCheckedThrowingContinuation { continuation in
                provider.loadFileRepresentation(forTypeIdentifier: identifier) { url, _ in
                    // File access ends when this callback returns.
                    guard let url else {
                        continuation.resume(throwing: LocalFailure("Copy a screenshot or still image first.")); return
                    }
                    continuation.resume(with: Result {
                        try ImageStudioMedia.read(url, limit: ImageStudioMedia.photoLimit)
                    })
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
            // Share the bounded file representation used by the Images editor.
            guard let photo = try await item.loadTransferable(type: ImageStudioPhoto.self) else {
                throw LocalFailure("A selected photo is unavailable. Choose it again after it downloads.")
            }
            result.append(try ImagePrompt.prepare(photo.png))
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
        (error as? CocoaError)?.code == .userCancelled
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
                if !Task.isCancelled, generation == token { failure = error.localizedDescription }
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
    @State private var target: ChatPhotoImportTarget?
    private let finished: () -> Void
    var inline = false

    init(finished: @escaping () -> Void = {}, inline: Bool = false) {
        self.finished = finished
        self.inline = inline
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if inline {
                Menu {
                    Button { choose(files: false) } label: {
                        Label(importer.busy ? "Preparing photos…" : "Photos", systemImage: "photo.on.rectangle")
                    }
                    Button { choose(files: true) } label: {
                        Label("Files", systemImage: "folder")
                    }
                    pasteButton
                } label: {
                    Group {
                        if importer.busy { ProgressView().controlSize(.small) }
                        else { Image(systemName: "photo.badge.plus").font(.system(size: 17, weight: .medium)) }
                    }
                        .foregroundStyle(Ink.paper)
                        .frame(width: 36, height: 36)
                        .background(Color.white.opacity(0.08), in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(importer.busy ? "Preparing photos…" : "Attach photo")
                .accessibilityIdentifier("chat-photo-menu")
            } else {
                Button { choose(files: false) } label: {
                    Label(importer.busy ? "Preparing photos…" : "Attach photos", systemImage: "photo.on.rectangle")
                }.accessibilityIdentifier("attach-photos")
                Button { choose(files: true) } label: {
                    Label("Attach photos from Files", systemImage: "folder")
                }.accessibilityIdentifier("attach-photo-files")
                pasteButton
            }
        }
        .buttonStyle(.borderless)
        .disabled(importer.busy || studio.draftPhotos.count >= ImagePrompt.maxPhotos || studio.locked)
        .photosPicker(isPresented: $pickingPhotos, selection: $photos, maxSelectionCount: max(1, target?.remaining ?? 4),
                      selectionBehavior: .ordered, matching: .images)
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
            guard !items.isEmpty, phase != .background, let target else { return }
            importer.start(target: target, count: items.count, studio: studio, load: { try await ChatPhotoImport.photos(items) }, finished: finished)
        }
        .onChange(of: phase) { _, phase in if phase == .background { invalidate() } }
        .onChange(of: studio.privacyEpoch) { _, _ in invalidate() }
        .onChange(of: studio.draftSession) { _, _ in invalidate() }
        .onChange(of: studio.library.lastThread) { _, _ in invalidate() }
        .onDisappear { invalidate() }
        .alert("Photo import", isPresented: Binding(get: { importer.failure != nil }, set: { if !$0 { importer.clearFailure() } })) {
            Button("OK") { importer.clearFailure() }
        } message: { Text(importer.failure ?? "") }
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
        importer.cancel(); target = nil; photos = []; pickingPhotos = false; pickingFiles = false
    }
}
