import Foundation

/// A replacement confirmation belongs to one readable draft and its existing
/// attachments. Never apply it to a different draft after the image is resized.
@MainActor struct ImageStudioChatTarget {
    private let thread: UUID?
    private let epoch: Int
    private let session: UUID
    private let provider: UUID?
    private let model: String?
    private let priorPhotos: [Data]
    private let priorFile: UploadContent?
    private let priorDraft: String
    private let lastEntry: UUID?
    var replacesImage: Bool { !priorPhotos.isEmpty }
    var canAppend: Bool { ImagePrompt.remaining(photos: priorPhotos.count, file: priorFile) > 0 }
    var needsConfirmation: Bool { replacesImage || priorFile != nil }

    init(studio: Studio) throws {
        guard !studio.locked, !studio.ephemeral, studio.tab == .images,
              studio.library.lastThread == nil || studio.thread != nil else {
            throw LocalFailure("Open an unlocked chat before attaching an image.")
        }
        if studio.thread != nil, studio.routeProvider == nil { throw LocalFailure("This chat’s provider was removed. Start another chat before attaching the image.") }
        thread = studio.library.lastThread; epoch = studio.privacyEpoch; session = studio.draftSession
        provider = studio.routeProvider?.id; model = studio.routeModel
        priorPhotos = studio.draftPhotos; priorFile = studio.uploadDraft
        priorDraft = studio.draft; lastEntry = studio.thread?.messages.last?.id
    }

    func attach(_ jpeg: Data, to studio: Studio, confirmed: Bool, append: Bool = false) throws {
        let current = try Self(studio: studio)
        guard current.thread == thread, current.epoch == epoch, current.session == session,
              current.provider == provider, current.model == model, studio.pendingPhotoImports.isEmpty,
              current.priorPhotos == priorPhotos, current.priorFile == priorFile,
              current.priorDraft == priorDraft, current.lastEntry == lastEntry else {
            throw LocalFailure("The destination or its attachments changed. Choose Attach to chat again.")
        }
        guard !needsConfirmation || confirmed else { throw LocalFailure("Confirm the attachment change first.") }
        if append || !replacesImage {
            try ChatPhotoImportTarget(studio: studio).append([jpeg], to: studio)
        } else {
            try DraftPhotoLayout.replaceFirst(with: jpeg, in: studio)
        }
        studio.tab = .chat
    }
}
