import AVFoundation
import Speech
import SwiftUI
import UIKit

@MainActor final class MediaCaptureDictation: ObservableObject {
    enum Phase { case idle, serverConsent, permissions, recording, finishing, review }
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var onDevice = false
    @Published var text = ""
    @Published var message: String?

    private var ticket: UUID?
    private var serverAllowed = false
    private var permissionsReady = false
    private var permissionTask: Task<Void, Never>?
    private var timer: Task<Void, Never>?
    private var recognizer: SFSpeechRecognizer?
    private var recognition: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var engine: AVAudioEngine?
    private var hasTap = false
    private var sessionActive = false
    private var previousCategory: (AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)?

    func begin(allowServer: Bool = false) {
        guard phase == .idle || phase == .serverConsent else { return }
        reset()
        guard let recognizer = SFSpeechRecognizer(locale: .current) else {
            message = "Speech recognition is unavailable for your current language."
            return
        }
        guard recognizer.supportsOnDeviceRecognition || allowServer else { phase = .serverConsent; return }
        let id = UUID()
        ticket = id
        self.recognizer = recognizer
        serverAllowed = allowServer
        phase = .permissions
        permissionTask = Task {
            guard !Task.isCancelled, ticket == id else { return }
            var speech = SFSpeechRecognizer.authorizationStatus()
            if speech == .notDetermined {
                speech = await withCheckedContinuation { continuation in
                    SFSpeechRecognizer.requestAuthorization { @Sendable status in continuation.resume(returning: status) }
                }
            }
            guard !Task.isCancelled, ticket == id else { return }
            guard speech == .authorized else {
                reset()
                message = "Speech recognition is off or restricted. Check Settings → Privacy & Security → Speech Recognition."
                return
            }
            let microphone: Bool
            switch AVAudioApplication.shared.recordPermission {
            case .granted: microphone = true
            case .undetermined: microphone = await AVAudioApplication.requestRecordPermission()
            default: microphone = false
            }
            guard !Task.isCancelled, ticket == id else { return }
            guard microphone else {
                reset()
                message = "Microphone access is off or restricted. Check Settings → Privacy & Security → Microphone."
                return
            }
            permissionTask = nil
            permissionsReady = true
            startWhenActive()
        }
    }

    func startWhenActive() {
        guard phase == .permissions, permissionsReady, UIApplication.shared.applicationState == .active,
              let recognizer, let id = ticket else { return }
        permissionsReady = false
        onDevice = recognizer.supportsOnDeviceRecognition
        guard onDevice || !RequestPolicy.localOnly else { reset(); message = "Offline recognition is unavailable for this language."; return }
        guard onDevice || serverAllowed else { reset(); phase = .serverConsent; return }
        do {
            guard recognizer.isAvailable else { throw LocalFailure("Speech recognition is currently unavailable. Try again later.") }
            let session = AVAudioSession.sharedInstance()
            previousCategory = (session.category, session.mode, session.categoryOptions)
            try session.setCategory(.record, mode: .measurement)
            try session.setActive(true)
            sessionActive = true
            guard session.isInputAvailable else { throw LocalFailure("No microphone is available.") }

            let engine = AVAudioEngine()
            self.engine = engine
            let input = engine.inputNode, format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { throw LocalFailure("The microphone is busy or unavailable.") }
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.taskHint = .dictation
            request.shouldReportPartialResults = true
            request.requiresOnDeviceRecognition = onDevice
            self.request = request
            input.installTap(onBus: 0, bufferSize: 1024, format: format, block: Self.audioTap(for: request))
            hasTap = true
            recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
                let words = result?.bestTranscription.formattedString
                let final = result?.isFinal == true, failure = error?.localizedDescription
                Task { @MainActor [weak self] in
                    guard let self, self.ticket == id else { return }
                    if let words, !words.isEmpty { self.text = words }
                    if final || failure != nil { self.finish(notice: failure) }
                }
            }
            engine.prepare()
            try engine.start()
            phase = .recording
            timer = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
                guard let self, self.ticket == id else { return }
                self.stop()
            }
        } catch { reset(); message = error.localizedDescription }
    }

    // The audio thread only feeds Speech; it never touches the UI actor or writes a file.
    private nonisolated static func audioTap(for request: SFSpeechAudioBufferRecognitionRequest) -> AVAudioNodeTapBlock {
        { buffer, _ in request.append(buffer) }
    }

    func stop() {
        guard phase == .recording, let id = ticket else { return }
        phase = .finishing
        timer?.cancel()
        stopInput()
        // Give Speech a chance to deliver its final words, without keeping the microphone on.
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            guard let self, self.ticket == id else { return }
            self.finish(notice: "Dictation ended. Only the words recognized so far are available.")
        }
    }

    private func finish(notice: String?) {
        releaseSession()
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            phase = .idle
            message = notice ?? "No speech was recognized. Try again when you’re ready."
        } else {
            phase = .review
            message = notice
        }
    }

    func interrupt() {
        guard phase == .recording || phase == .finishing else { return }
        reset()
        message = "Recording was interrupted. The transcription was discarded."
    }

    func reset() {
        releaseSession()
        phase = .idle; onDevice = false; text = ""; message = nil
    }

    private func releaseSession() {
        ticket = nil // Invalidate queued permission, timer and recognition callbacks first.
        permissionsReady = false; serverAllowed = false
        permissionTask?.cancel(); permissionTask = nil
        timer?.cancel(); timer = nil
        stopInput()
        recognition?.cancel(); recognition = nil; request = nil; recognizer = nil
    }

    private func stopInput() {
        if let engine {
            if engine.isRunning { engine.stop() }
            if hasTap { engine.inputNode.removeTap(onBus: 0); hasTap = false }
            request?.endAudio()
            self.engine = nil
        }
        if let previousCategory {
            let session = AVAudioSession.sharedInstance()
            if sessionActive { try? session.setActive(false, options: .notifyOthersOnDeactivation); sessionActive = false }
            try? session.setCategory(previousCategory.0, mode: previousCategory.1, options: previousCategory.2)
            self.previousCategory = nil
        }
    }
}
