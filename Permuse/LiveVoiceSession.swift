import AVFoundation
import Combine
import Speech
import SwiftUI
import UIKit

@MainActor final class LiveVoiceSession: ObservableObject {
    @Published private(set) var turns = LiveVoiceTurns()
    @Published private(set) var notice: String?
    @Published var typed = ""
    let mic = MediaCaptureDictation()
    private let player = LiveVoicePlayback()
    private weak var studio: Studio?
    private var target: LiveVoiceDestination?
    private var receipt: LiveVoiceReceipt?
    private var sceneActive = false
    private var serverConsent = false
    private var endOfTurn: Task<Void, Never>?
    private var lastPartial: String?
    private var speechChanges: AnyCancellable?
    private let deviceAvailable: @MainActor () -> Bool

    init(deviceAvailable: @escaping @MainActor () -> Bool = {
        UIApplication.shared.applicationState == .active && UIApplication.shared.isProtectedDataAvailable
    }) {
        self.deviceAvailable = deviceAvailable
        // Read one settled snapshot. Dictation publishes phase, final words and an optional
        // error in the same main-actor call; an error with partial words must never send.
        speechChanges = mic.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.speechChanged()
        }
    }

    func appear(in studio: Studio, phase: ScenePhase) {
        self.studio = studio
        target = LiveVoiceDestination(studio)
        sceneActive = phase == .active
    }

    func leave() {
        sceneActive = false
        stop(); studio = nil; target = nil
    }

    func changeScene(_ phase: ScenePhase) {
        sceneActive = phase == .active
        switch phase {
        case .active:
            refresh()
            // Only finish the user's pending permission request. Never resume a paused session.
            if case .listening = turns.phase, mic.phase == .permissions, ready() { mic.startWhenActive() }
        case .inactive:
            if case .listening = turns.phase, mic.phase == .permissions { return }
            interrupted("Voice conversation paused when the app became inactive.")
        case .background: privacyStop()
        @unknown default: privacyStop()
        }
    }

    func privacyStop() { stop(); notice = "Voice conversation stopped. Start again when you’re ready." }

    func start() {
        guard turns.canStart, ready() else { return }
        guard typed.isEmpty else { notice = "Send or clear your typed turn before starting the microphone."; return }
        if let id = turns.start() { beginListening(id) }
    }

    func allowAppleSpeech() {
        guard case .listening = turns.phase, mic.phase == .serverConsent, ready(), !player.busy else { return }
        serverConsent = true
        mic.begin(allowServer: true)
    }

    func sendTyped() {
        guard turns.canStart, ready(), let id = turns.beginTyped() else { return }
        submit(typed, turn: id)
    }

    func finishTurn() {
        guard case .listening = turns.phase, mic.phase == .recording, ready() else { return }
        cancelTimer(); mic.stop()
    }

    private func beginListening(_ id: UUID) {
        guard turns.phase == .listening(id), ready() else { return }
        guard !player.busy else { pause("Playback is still ending. Resume once it has stopped."); return }
        notice = nil; cancelTimer(); lastPartial = nil
        mic.begin(allowServer: serverConsent)
    }

    private func speechChanged() {
        guard case let .listening(id) = turns.phase else { return }
        objectWillChange.send() // The screen also displays live partials and permission status.
        switch mic.phase {
        case .idle:
            if let message = mic.message { pause(message) }
        case .permissions, .serverConsent: break
        case .finishing: cancelTimer()
        case .recording:
            guard captureAllowed() else { return }
            let partial = mic.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard lastPartial != partial else { return }
            lastPartial = partial
            cancelTimer()
            endOfTurn = Task { [weak self] in
                // Stop a silent session. Once words arrive, give the speaker time to finish.
                do { try await Task.sleep(for: .seconds(partial.isEmpty ? 15 : 2)) } catch { return }
                guard let self, self.turns.phase == .listening(id), self.mic.phase == .recording,
                      self.mic.text.trimmingCharacters(in: .whitespacesAndNewlines) == partial else { return }
                if partial.isEmpty { self.pause("No speech heard. Resume to listen again, or type a turn.") }
                else { self.finishTurn() }
            }
        case .review:
            guard captureAllowed() else { return }
            switch turns.recognized(mic.text, failure: mic.message, for: id) {
            case .obsolete: break
            case .review(let words, let failure):
                pause("\(failure) Review the words below before sending."); typed = words
            case .send(let words):
                cancelTimer(); mic.reset(); submit(words, turn: id)
            }
        }
    }

    private func submit(_ text: String, turn: UUID) {
        guard ready(), let studio, var target else { return }
        do {
            let sent = try LiveVoiceChat.send(text, to: target, in: studio)
            target.thread = sent.thread // Studio assigns the thread ID on a new chat's first send.
            self.target = target
            receipt = sent; turns.sent(turn, reply: sent.reply); typed = ""; notice = nil
        } catch {
            pause(error.localizedDescription); typed = text
        }
    }

    /// Called on changes to the visible conversation, its request, or its draft.
    func refresh() {
        guard let studio else { return }
        guard checkDestination(studio), foreground else { return }
        switch turns.phase {
        case .listening, .speaking, .interrupting:
            _ = ready()
        case .waiting(let id, _):
            guard receipt?.reply == id, let row = studio.thread?.messages.last, row.id == id else {
                pause("The active reply changed. Resume to start a new turn."); return
            }
            if row.state == .writing && studio.working == receipt?.thread { return }
            receipt = nil
            guard ready() else { return }
            guard row.state == .complete, !row.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                _ = turns.replyEnded(id, playable: false)
                pause(row.note ?? "No complete reply was received. You can start another turn."); return
            }
            guard turns.replyEnded(id, playable: true) else { return } // Typed mode stays silent.
            guard row.text.utf8.count <= 24_000 else { pause("This reply is long. Read it in the transcript, then resume when ready."); return }
            guard mic.phase == .idle, player.speak(row.text, ended: { [weak self] normal in
                self?.playbackEnded(id, normally: normal)
            }) else { pause("The reply could not be read aloud. It is available in the transcript."); return }
        default: break
        }
    }

    private func playbackEnded(_ reply: UUID, normally: Bool) {
        guard turns.phase == .speaking(reply) || turns.phase == .interrupting(reply) else { return }
        if let next = turns.playbackEnded(reply, finished: normally) { beginListening(next) }
        else { pause("Playback was interrupted. Resume or type when you’re ready.") }
    }

    func interruptReply() {
        switch turns.phase {
        case .waiting:
            let next = turns.interrupt()
            cancelOwnedReply()
            if let next { beginListening(next) }
        case .speaking:
            _ = turns.interrupt(); player.interrupt()
        default: break
        }
    }

    func interrupted(_ reason: String) { if !turns.canStart { pause(reason) } }

    func pause(_ reason: String? = nil) {
        turns.pause(); releaseResources(); notice = reason
    }

    func stop() {
        turns.stop(); releaseResources(); typed = ""; serverConsent = false; notice = nil
    }

    private func releaseResources() {
        cancelTimer(); lastPartial = nil; mic.reset(); player.stop(); cancelOwnedReply()
    }

    private func cancelTimer() { endOfTurn?.cancel(); endOfTurn = nil }

    private func cancelOwnedReply() {
        let owned = receipt; receipt = nil
        if let studio { LiveVoiceChat.cancel(owned, in: studio) }
    }

    private var foreground: Bool {
        sceneActive && deviceAvailable()
    }

    private func checkDestination(_ studio: Studio) -> Bool {
        let now = LiveVoiceDestination(studio)
        guard now == target else {
            stop(); target = now; notice = "The conversation or provider changed. Start a new turn when ready."; return false
        }
        return true
    }

    private func ready() -> Bool {
        guard let studio else { return false }
        guard foreground else { privacyStop(); return false }
        guard checkDestination(studio) else { return false }
        guard let target else { pause("Unlock a chat and choose its provider and model first."); return false }
        do { try LiveVoiceChat.checkReady(studio, for: target); return true }
        catch { pause(error.localizedDescription); return false }
    }

    private func captureAllowed() -> Bool {
        guard ready() else { return false }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized, AVAudioApplication.shared.recordPermission == .granted else {
            pause("Speech or microphone access changed. This turn was not sent. You can type instead."); return false
        }
        return true
    }
}
