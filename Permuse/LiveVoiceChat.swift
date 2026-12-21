import Foundation

/// Pin the destination the user agreed to, including the new-chat slot and lock generation.
struct LiveVoiceDestination: Equatable {
    var thread: UUID?
    let provider: UUID
    let model: String
    let privacyEpoch: Int

    @MainActor init?(_ studio: Studio) {
        guard !studio.locked, studio.library.lastThread == studio.thread?.id,
              let provider = studio.routeProvider, let model = studio.routeModel else { return nil }
        self.thread = studio.library.lastThread
        self.provider = provider.id
        self.model = model
        self.privacyEpoch = studio.privacyEpoch
    }
}

struct LiveVoiceReceipt: Equatable {
    let thread: UUID
    let reply: UUID
}

@MainActor enum LiveVoiceChat {
    static func checkReady(_ studio: Studio, for target: LiveVoiceDestination) throws {
        guard LiveVoiceDestination(studio) == target else { throw LocalFailure("The conversation or provider changed. Start again in the chat you want to use.") }
        guard studio.working == nil, !studio.preparingBrief else { throw LocalFailure("Wait for the current request to finish before starting a turn.") }
        guard studio.pendingPhotoImports.isEmpty, studio.draft.isEmpty, studio.imageDraft == nil, studio.uploadDraft == nil else {
            throw LocalFailure("Your chat has an unsent draft or attachment. Finish it in chat before using voice conversation.")
        }
    }

    /// Synchronous on the UI actor: a failed send cannot leave an unsolicited draft behind.
    static func send(_ raw: String, to target: LiveVoiceDestination, in studio: Studio) throws -> LiveVoiceReceipt {
        try checkReady(studio, for: target)
        let words = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, words.utf8.count <= 100_000 else { throw LocalFailure("Enter a turn between 1 byte and 100 KB.") }
        guard OfflineCommand.parse(words) == nil else { throw LocalFailure("Run offline commands in the chat composer.") }
        studio.draft = words
        studio.send()
        guard let thread = studio.thread, studio.working == thread.id,
              let row = thread.messages.last, row.role == .assistant, row.state == .writing else {
            if studio.draft == words { studio.draft = "" }
            throw LocalFailure(studio.notice ?? "Could not send this turn. Check your provider and model.")
        }
        return LiveVoiceReceipt(thread: thread.id, reply: row.id)
    }

    static func cancel(_ receipt: LiveVoiceReceipt?, in studio: Studio) {
        guard let receipt, studio.working == receipt.thread,
              let row = studio.library.threads.first(where: { $0.id == receipt.thread })?.messages.last,
              row.id == receipt.reply, row.state == .writing else { return }
        studio.stop()
    }
}
