import Foundation

/// One owner for each listen, send, and utterance. Duplicate or obsolete callbacks have no effect.
struct LiveVoiceTurns: Equatable {
    enum Input: Equatable { case voice, keyboard }
    enum Phase: Equatable {
        case stopped, paused
        case listening(UUID), submitting(UUID, Input), waiting(UUID, Input)
        case speaking(UUID), interrupting(UUID)
    }
    private(set) var phase: Phase = .stopped

    var canStart: Bool { phase == .stopped || phase == .paused }

    private mutating func listen() -> UUID {
        let id = UUID(); phase = .listening(id); return id
    }
    mutating func start() -> UUID? { guard canStart else { return nil }; return listen() }

    enum Final: Equatable { case obsolete, send(String), review(String, String) }
    mutating func recognized(_ text: String, failure: String?, for turn: UUID) -> Final {
        guard phase == .listening(turn) else { return .obsolete }
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let problem = failure ?? (words.isEmpty ? "No speech was recognized." : nil)
        if let problem {
            phase = .paused; return .review(words, problem)
        }
        phase = .submitting(turn, .voice); return .send(words)
    }
    mutating func beginTyped() -> UUID? {
        guard canStart else { return nil }
        let id = UUID(); phase = .submitting(id, .keyboard); return id
    }
    mutating func sent(_ turn: UUID, reply: UUID) {
        guard case let .submitting(token, input) = phase, token == turn else { return }
        phase = .waiting(reply, input)
    }
    /// Only a successful, nonempty reply to a voice turn can start playback.
    mutating func replyEnded(_ reply: UUID, playable: Bool) -> Bool {
        guard case let .waiting(id, input) = phase, id == reply else { return false }
        if playable && input == .voice { phase = .speaking(id); return true }
        phase = .paused; return false
    }
    /// For playback, wait for the synthesizer to acknowledge the interrupt before listening.
    mutating func interrupt() -> UUID? {
        switch phase {
        case .waiting(_, .voice): return listen()
        case .waiting(_, .keyboard): phase = .paused
        case .speaking(let id): phase = .interrupting(id)
        default: break
        }
        return nil
    }
    mutating func playbackEnded(_ reply: UUID, finished: Bool) -> UUID? {
        if phase == .interrupting(reply) { return listen() }
        guard phase == .speaking(reply) else { return nil }
        if finished { return listen() }
        phase = .paused; return nil
    }
    mutating func pause() { phase = .paused }
    mutating func stop() { phase = .stopped }
}
