import AVFoundation
import Speech
import SwiftUI
import UniformTypeIdentifiers

enum AudioDraft {
    static func summary(_ raw: String) throws -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw LocalFailure("No speech was recognized.") }
        let draft = "Summarize the following transcript. Include key decisions and action items if present.\n\nTranscript:\n" + text
        guard draft.utf8.count <= 100_000 else { throw LocalFailure("Shorten the transcript first.") }
        return draft
    }

    static func validate(_ url: URL) async throws {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard url.isFileURL, info.isRegularFile == true, info.isSymbolicLink != true,
              let bytes = info.fileSize, (1...32_000_000).contains(bytes) else {
            throw LocalFailure("Choose a downloaded audio file of 32 MB or less.")
        }
        let file = try AVAudioFile(forReading: url)
        guard file.length > 0, file.processingFormat.sampleRate > 0,
              Double(file.length) / file.processingFormat.sampleRate <= 60 else {
            throw LocalFailure("Choose a clip up to one minute long.")
        }
    }
}

@MainActor private final class LocalAudioReader: ObservableObject {
    @Published var busy = false
    @Published var transcript = ""
    @Published var message: String?
    private var access: URL?
    private var recognizer: SFSpeechRecognizer?
    private var recognition: SFSpeechRecognitionTask?
    private var work: Task<Void, Never>?
    private var generation = UUID()

    func start(_ url: URL) {
        reset()
        let token = generation
        if url.startAccessingSecurityScopedResource() { access = url }
        busy = true
        work = Task {
            do {
                try Task.checkCancellation()
                try await AudioDraft.validate(url)
                try Task.checkCancellation()
                var status = SFSpeechRecognizer.authorizationStatus()
                if status == .notDetermined {
                    status = await withCheckedContinuation { continuation in
                        SFSpeechRecognizer.requestAuthorization { @Sendable value in continuation.resume(returning: value) }
                    }
                }
                try Task.checkCancellation()
                guard status == .authorized else { throw LocalFailure("Allow speech recognition in Settings first.") }
                guard let engine = SFSpeechRecognizer(locale: .current), engine.supportsOnDeviceRecognition,
                      engine.isAvailable else { throw LocalFailure("On-device transcription isn’t available for this language.") }
                recognizer = engine
                let request = SFSpeechURLRecognitionRequest(url: url)
                request.requiresOnDeviceRecognition = true
                request.shouldReportPartialResults = false
                request.addsPunctuation = true
                recognition = engine.recognitionTask(with: request) { @Sendable [weak self] result, error in
                    guard result?.isFinal == true || error != nil else { return }
                    let text = error == nil ? result?.bestTranscription.formattedString : nil
                    Task { @MainActor in
                        guard let self, self.generation == token else { return }
                        self.reset()
                        if let text, !text.isEmpty { self.transcript = text }
                        else { self.message = "No transcription available. Try a clearer recording or check offline language support." }
                    }
                }
                try await Task.sleep(for: .seconds(100))
                throw LocalFailure("Transcription timed out. Try a shorter recording.")
            } catch {
                guard generation == token else { return }
                reset(); message = (error as? LocalFailure)?.localizedDescription ?? "Could not read this audio file."
            }
        }
    }

    func reset() {
        generation = UUID(); work?.cancel(); work = nil
        recognition?.cancel(); recognition = nil; recognizer = nil
        access?.stopAccessingSecurityScopedResource(); access = nil
        busy = false; message = nil; transcript = ""
    }
}

@MainActor struct MediaAudioReview: View {
    let scope: MediaScope
    @EnvironmentObject private var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @StateObject private var reader = LocalAudioReader()
    @State private var choosing = false

    var body: some View {
        List {
            if reader.busy {
                ProgressView("Transcribing on this iPhone…")
                Button("Cancel", role: .cancel) { reader.reset() }
            } else {
                Section {
                    Button("Choose audio file…") { choosing = true }
                } footer: {
                    Text("Up to 1 minute and 32 MB. Speech recognition runs on this iPhone in its current language. The recording is never attached.")
                }
                if !reader.transcript.isEmpty {
                    Section {
                        TextEditor(text: $reader.transcript).frame(minHeight: 180).accessibilityLabel("Review transcript")
                        Button("Add summary request to draft") {
                            do {
                                try scope.append(AudioDraft.summary(reader.transcript), to: studio)
                                reader.reset(); dismiss()
                            } catch { reader.message = error.localizedDescription }
                        }
                        Button("Discard transcript", role: .destructive) { reader.reset() }
                    } header: { Text("Review transcript") } footer: {
                        Text("Adds your edited transcript and a request to summarize it. Your provider receives the draft only if you send it.")
                    }
                }
            }
            if let message = reader.message { Text(verbatim: message).foregroundStyle(.secondary) }
        }.folioForm().navigationTitle("Audio to draft")
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.audio]) { result in
            guard phase != .background, MediaScope(studio) == scope else { return }
            switch result {
            case .success(let url): reader.start(url)
            case .failure(let error):
                if !ChatPhotoImport.isPickerCancellation(error) { reader.message = "Could not open this recording." }
            }
        }
        .onDisappear { reader.reset() }
        .modifier(MediaReviewGuard(scope: scope))
        .onChange(of: phase) { _, next in if next == .background { reader.reset() } }
    }
}
