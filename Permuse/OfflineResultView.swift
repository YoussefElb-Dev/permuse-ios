import SwiftUI

/// Keep the command editable until the user chooses to replace it. Do not
/// include history, attachments, saved memory or a provider in the tool input.
struct OfflineRequest: Identifiable {
    let id = UUID()
    let command: OfflineCommand
    private let session: UUID
    private let epoch: Int
    private let original: String
    private let owner: ObjectIdentifier

    @MainActor init(command: OfflineCommand, studio: Studio) {
        self.command = command
        session = studio.draftSession
        epoch = studio.privacyEpoch
        original = studio.draft
        owner = ObjectIdentifier(studio)
    }

    @MainActor func replace(with result: String, in studio: Studio) -> Bool {
        guard !studio.locked, studio.library.lastThread == studio.thread?.id, studio.privacyEpoch == epoch,
              ObjectIdentifier(studio) == owner, studio.draftSession == session, studio.draft == original,
              studio.pendingPhotoImports.isEmpty, studio.working == nil,
              !result.isEmpty, result.utf8.count <= 100_000 else { return false }
        studio.draft = result
        return true
    }
}

struct OfflineResultView: View {
    let request: OfflineRequest
    @EnvironmentObject private var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var output: String?
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            Form {
                if let output {
                    Section("Result") {
                        Text(verbatim: output).textSelection(.enabled)
                        Button("Use result") {
                            if phase == .active, request.replace(with: output, in: studio) { dismiss() }
                            else { failure = "The draft changed. Run the command again." }
                        }
                    }
                } else if failure == nil { ProgressView("Running on this iPhone…") }
                if let failure { Text(verbatim: failure).foregroundStyle(Ink.accent) }
                Text("Only the command text is used. Use result replaces the command in your draft, keeps attachments and does not send.")
                    .font(.footnote).foregroundStyle(Ink.muted)
            }
            .folioForm().privacySensitive().navigationTitle("On this iPhone")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .task {
                do {
                    let command = request.command
                    let value = try command.run()
                    let result: String
                    if command.tool == .local {
                        result = try await OnDeviceIntelligence.generate(instructions: "Answer the supplied question. Use only the supplied text and your own knowledge. Do not claim external actions or live access.", input: value)
                    } else { result = value }
                    try Task.checkCancellation()
                    guard !result.isEmpty, result.utf8.count <= 100_000 else { throw LocalFailure("No usable result. Try a shorter request.") }
                    output = result
                } catch { if !Task.isCancelled { failure = error.localizedDescription } }
            }
            .onChange(of: phase) { _, next in if next == .background { dismiss() } }
            .onChange(of: studio.privacyEpoch) { _, _ in dismiss() }
            .onChange(of: studio.draftSession) { _, _ in dismiss() }
        }
    }
}
