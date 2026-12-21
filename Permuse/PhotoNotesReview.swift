import SwiftUI
import UIKit
import Vision

/// The user reviews local observations before adding them. Unlike an import,
/// replacing photos with notes must also revalidate the exact draft text.
@MainActor struct PhotoNotesTarget: Identifiable {
    let id = UUID()
    let photos: [Data]
    private let target: ChatPhotoImportTarget
    private let text: String

    init(studio: Studio) throws {
        target = try ChatPhotoImportTarget(studio: studio)
        guard !studio.draftPhotos.isEmpty, studio.pendingPhotoImports.isEmpty else {
            throw LocalFailure("Wait for photos to finish loading first.")
        }
        photos = studio.draftPhotos
        text = studio.draft
    }

    func apply(_ notes: String, to studio: Studio, removePhotos: Bool) throws {
        guard try ChatPhotoImportTarget(studio: studio) == target, studio.draft == text,
              studio.pendingPhotoImports.isEmpty else {
            throw LocalFailure("The draft changed. Reopen photo notes from the intended chat.")
        }
        try studio.appendDeviceText(notes)
        if removePhotos { studio.draftPhotos = [] }
    }
}

private enum LocalPhotoReader {
    static func read(_ photos: [Data]) async throws -> String {
        var sections: [String] = []
        var remaining = MediaCaptureOCR.maxTextBytes
        for (index, data) in photos.enumerated() {
            try Task.checkCancellation()
            let pixels = try ImageStudioMedia.raster(data, maxSide: ImagePrompt.maxSide)
            let text = try await MediaCaptureOCR.recognize(UIImage(cgImage: pixels), limit: remaining)
            try Task.checkCancellation()
            let request = VNClassifyImageRequest()
            // Classification is supplementary; keep readable text if it is unavailable.
            try? VNImageRequestHandler(cgImage: pixels, options: [:]).perform([request])
            try Task.checkCancellation()
            let labels = (request.results ?? []).filter { $0.confidence >= 0.65 }.prefix(5)
                .map { $0.identifier.replacingOccurrences(of: "_", with: " ") }
            var lines = ["Photo \(index + 1) · on-device observations"]
            if !labels.isEmpty { lines.append("Possible subjects: " + labels.joined(separator: ", ")) }
            if !text.isEmpty { lines.append("Recognized text:\n" + text) }
            guard lines.count > 1 else {
                throw LocalFailure("No text or clear subjects found in photo \(index + 1). Try a clearer image or a vision model.")
            }
            let section = lines.joined(separator: "\n")
            remaining -= section.utf8.count + (sections.isEmpty ? 0 : 2)
            guard remaining >= 0 else { throw LocalFailure("Photo notes exceed 60 KB. Try fewer photos.") }
            sections.append(section)
        }
        return sections.joined(separator: "\n\n")
    }
}

struct PhotoNotesReview: View {
    @EnvironmentObject private var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    let target: PhotoNotesTarget
    @State private var notes = ""
    @State private var loading = true
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            Form {
                if loading { ProgressView("Reading photos on this iPhone…") }
                else {
                    Section {
                        TextEditor(text: $notes).frame(minHeight: 180).accessibilityLabel("Photo notes")
                    } footer: {
                        Text("Review for mistakes. Notes are text, not the image. Nothing is sent until you send your draft.")
                    }
                    Section {
                        Button("Add notes and keep photos") { apply(remove: false) }
                        Button("Replace draft photos with notes") { apply(remove: true) }
                    } footer: {
                        Text("For a text-only model, replace the photos. Earlier messages and original files are unchanged. Check Send preview before sharing.")
                    }.disabled(notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if let failure { Text(verbatim: failure).foregroundStyle(Ink.accent) }
            }
            .folioForm().privacySensitive().navigationTitle("Photo notes")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task {
                do {
                    let result = try await LocalPhotoReader.read(target.photos)
                    try Task.checkCancellation()
                    notes = result
                } catch { if !Task.isCancelled { failure = error.localizedDescription } }
                loading = false
            }
            .onChange(of: phase) { _, next in if next == .background { dismiss() } }
            .onChange(of: studio.privacyEpoch) { _, _ in dismiss() }
            .onChange(of: studio.draftSession) { _, _ in dismiss() }
        }
    }

    private func apply(remove: Bool) {
        guard phase == .active else { return }
        do { try target.apply(notes, to: studio, removePhotos: remove); dismiss() }
        catch { failure = error.localizedDescription }
    }
}
