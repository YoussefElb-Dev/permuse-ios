import SwiftUI
import AVFoundation

/// Uses the iPhone's synthesizer. No network request or microphone permission.
@MainActor final class ReplyReader: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published private(set) var active:UUID?
    private let synth=AVSpeechSynthesizer()
    private var last:AVSpeechUtterance?
    override init(){super.init();synth.delegate=self}
    func read(_ entry:Entry){
        stop();guard entry.role == .assistant,entry.state != .writing,!entry.text.isEmpty else{return}
        let u=AVSpeechUtterance(string:entry.text);u.voice=AVSpeechSynthesisVoice(language:Locale.preferredLanguages.first ?? "en-US");active=entry.id;last=u;synth.speak(u)
    }
    func stop(){last=nil;active=nil;if synth.isSpeaking{synth.stopSpeaking(at:.immediate)}}
    nonisolated func speechSynthesizer(_ synthesizer:AVSpeechSynthesizer,didFinish utterance:AVSpeechUtterance){Task{@MainActor [weak self] in if self?.last === utterance {self?.last=nil;self?.active=nil}}}
    nonisolated func speechSynthesizer(_ synthesizer:AVSpeechSynthesizer,didCancel utterance:AVSpeechUtterance){Task{@MainActor [weak self] in if self?.last === utterance {self?.last=nil;self?.active=nil}}}
}
