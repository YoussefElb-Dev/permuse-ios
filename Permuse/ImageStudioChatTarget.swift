import Foundation

/// A replacement confirmation belongs to one readable draft and its existing
/// attachments. Never apply it to a different draft after the image is resized.
@MainActor struct ImageStudioChatTarget {
    private let thread: UUID?
    private let epoch: Int
    private let provider: UUID?
    private let model: String?
    private let priorImage: Data?
    private let priorFile: UploadContent?
    var replacesImage: Bool { priorImage != nil }
    var needsConfirmation: Bool { replacesImage || priorFile != nil }

    init(studio: Studio) throws {
        guard !studio.locked, !studio.ephemeral, studio.tab == .images,
              studio.library.lastThread == nil || studio.thread != nil else {
            throw LocalFailure("Open an unlocked chat before attaching an image.")
        }
        if studio.thread != nil, studio.routeProvider == nil { throw LocalFailure("This chat’s provider was removed. Start another chat before attaching the image.") }
        thread = studio.library.lastThread; epoch = studio.privacyEpoch
        provider = studio.routeProvider?.id; model = studio.routeModel
        priorImage = studio.imageDraft; priorFile = studio.uploadDraft
    }

    func attach(_ jpeg: Data, to studio: Studio, confirmed: Bool) throws {
        let current = try Self(studio: studio)
        guard current.thread == thread, current.epoch == epoch, current.provider == provider, current.model == model,
              current.priorImage == priorImage, current.priorFile == priorFile else {
            throw LocalFailure("The destination or its attachments changed. Choose Attach to chat again.")
        }
        guard !needsConfirmation || confirmed else { throw LocalFailure("Confirm the attachment change first.") }
        studio.imageDraft = jpeg; studio.tab = .chat
    }
}
