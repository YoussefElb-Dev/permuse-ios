import AVFoundation

/// Unlike a read-aloud toggle, turn taking must distinguish a normal end from cancellation.
@MainActor final class LiveVoicePlayback: NSObject, AVSpeechSynthesizerDelegate {
    private let synth = AVSpeechSynthesizer()
    private var current: AVSpeechUtterance?
    private var stopRequested = false
    private var completion: ((Bool) -> Void)?
    var busy: Bool { current != nil || synth.isSpeaking || synth.isPaused }

    override init() {
        super.init()
        synth.usesApplicationAudioSession = false
        synth.delegate = self
    }

    func speak(_ text: String, ended: @escaping (Bool) -> Void) -> Bool {
        guard !busy else { return false }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: Locale.preferredLanguages.first ?? Locale.current.identifier)
        current = utterance; completion = ended; stopRequested = false
        synth.speak(utterance)
        return true
    }

    func interrupt() {
        guard current != nil else { return }
        stopRequested = true
        // An utterance can still be queued. Keep it owned until didCancel or didFinish.
        _ = synth.stopSpeaking(at: .immediate)
    }

    func stop() { completion = nil; interrupt() }

    private func ended(_ utterance: AVSpeechUtterance, normally: Bool) {
        guard current === utterance else { return }
        let callback = completion
        current = nil; completion = nil; stopRequested = false
        callback?(normally)
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            if let self, self.current === utterance, self.stopRequested { self.interrupt() }
        }
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in self?.ended(utterance, normally: true) }
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in self?.ended(utterance, normally: false) }
    }
}
