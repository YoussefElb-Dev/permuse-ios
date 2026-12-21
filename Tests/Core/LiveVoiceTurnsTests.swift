import XCTest
@testable import PermuseCore

final class LiveVoiceTurnsTests: XCTestCase {
    private func waiting(_ state: inout LiveVoiceTurns) throws -> UUID {
        let turn = try XCTUnwrap(state.start()), reply = UUID()
        XCTAssertEqual(state.recognized(" First turn ", failure: nil, for: turn), .send("First turn"))
        state.sent(turn, reply: reply)
        return reply
    }

    func testOneSendPerFinalAndOnlyTheMatchingVoiceReplyCanOpenTheNextTurn() throws {
        var state = LiveVoiceTurns()
        let first = try XCTUnwrap(state.start()), reply = UUID()
        XCTAssertEqual(state.recognized("Hello", failure: nil, for: first), .send("Hello"))
        XCTAssertEqual(state.recognized("Hello", failure: nil, for: first), .obsolete)
        state.sent(first, reply: reply)
        XCTAssertNil(state.start()); XCTAssertNil(state.beginTyped())
        XCTAssertFalse(state.replyEnded(UUID(), playable: true))
        XCTAssertTrue(state.replyEnded(reply, playable: true))
        XCTAssertEqual(state.phase, .speaking(reply)); XCTAssertNil(state.start())
        XCTAssertFalse(state.replyEnded(reply, playable: true)); XCTAssertNil(state.playbackEnded(UUID(), finished: true))
        let next = try XCTUnwrap(state.playbackEnded(reply, finished: true))
        XCTAssertNotEqual(next, first)
        XCTAssertEqual(state.recognized("Late callback", failure: nil, for: first), .obsolete)
        XCTAssertNil(state.playbackEnded(reply, finished: true)); XCTAssertEqual(state.phase, .listening(next))
    }

    func testInterruptDuringPlaybackRequiresAcknowledgmentAndStopInvalidatesIt() throws {
        var state = LiveVoiceTurns()
        let reply = try waiting(&state)
        XCTAssertTrue(state.replyEnded(reply, playable: true)); XCTAssertNil(state.interrupt())
        XCTAssertEqual(state.phase, .interrupting(reply)); XCTAssertNil(state.start()); XCTAssertNil(state.beginTyped())
        XCTAssertNil(state.playbackEnded(UUID(), finished: false))
        let next = try XCTUnwrap(state.playbackEnded(reply, finished: false))
        XCTAssertEqual(state.phase, .listening(next))
        state.stop()
        XCTAssertEqual(state.recognized("Stale", failure: nil, for: next), .obsolete)
        XCTAssertNil(state.playbackEnded(reply, finished: true)); XCTAssertEqual(state.phase, .stopped)
    }

    func testPauseDuringInterruptNeverRestartsTheMicrophone() throws {
        var state = LiveVoiceTurns(); let reply = try waiting(&state)
        XCTAssertTrue(state.replyEnded(reply, playable: true)); _ = state.interrupt(); state.pause()
        XCTAssertNil(state.playbackEnded(reply, finished: false)); XCTAssertEqual(state.phase, .paused)
    }

    func testInterruptedProviderCannotSpeakAReplyAfterTheNextTurnBegins() throws {
        var state = LiveVoiceTurns(); let oldReply = try waiting(&state)
        let next = try XCTUnwrap(state.interrupt())
        XCTAssertFalse(state.replyEnded(oldReply, playable: true)); XCTAssertEqual(state.phase, .listening(next))
    }

    func testPartialWordsOnErrorAndSilenceNeverTriggerASend() throws {
        var state = LiveVoiceTurns(); let first = try XCTUnwrap(state.start())
        XCTAssertEqual(state.recognized("partial", failure: "Interrupted", for: first), .review("partial", "Interrupted"))
        XCTAssertEqual(state.recognized("late final", failure: nil, for: first), .obsolete)
        state.sent(first, reply: UUID()); XCTAssertEqual(state.phase, .paused)
        let next = try XCTUnwrap(state.start())
        guard case .review = state.recognized("  \n", failure: nil, for: next) else { return XCTFail("Silence must not send") }
        XCTAssertEqual(state.phase, .paused)
    }

    func testFailedReplyAndUnrequestedPlaybackCancellationRequireExplicitResume() throws {
        var state = LiveVoiceTurns(); let failed = try waiting(&state)
        XCTAssertFalse(state.replyEnded(failed, playable: false)); XCTAssertEqual(state.phase, .paused)
        XCTAssertFalse(state.replyEnded(failed, playable: true))
        let spoken = try waiting(&state); XCTAssertTrue(state.replyEnded(spoken, playable: true))
        XCTAssertNil(state.playbackEnded(spoken, finished: false)); XCTAssertEqual(state.phase, .paused)
    }

    func testTypedTurnStaysSilentEvenAfterASuccessfulReply() throws {
        var state = LiveVoiceTurns(); let turn = try XCTUnwrap(state.beginTyped()), reply = UUID()
        state.sent(turn, reply: reply); XCTAssertFalse(state.replyEnded(reply, playable: true))
        XCTAssertNil(state.playbackEnded(reply, finished: true)); XCTAssertEqual(state.phase, .paused)
    }
}
