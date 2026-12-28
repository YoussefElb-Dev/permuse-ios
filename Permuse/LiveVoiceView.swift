import AVFoundation
import Combine
import SwiftUI
import UIKit

@MainActor struct LiveVoiceView: View {
    @EnvironmentObject private var studio: Studio
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var type
    @AppMotion private var motion
    @StateObject private var session = LiveVoiceSession()
    @FocusState private var typing: Bool

    var body: some View {
        List {
            Section {
                phaseHeader
                if let notice = session.notice { AssistantToolNote(notice) }
                controls
            } header: { Text("Hands-free conversation") } footer: {
                Text("Start sends each finished turn and this chat’s context to the displayed provider. After a reply is read aloud, the microphone opens for your next turn. Pause at any time.")
            }
            keyboard
            transcript
        }
        .folioForm().navigationTitle("Voice conversation").navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .accessibilityHidden(scenePhase != .active || studio.locked)
        .overlay {
            if scenePhase != .active || studio.locked {
                ZStack { Ink.canvas.ignoresSafeArea(); Label("Conversation hidden", systemImage: "lock") }
            }
        }
        .liveStatus(.voice, active: !session.turns.canStart, in: studio)
        .onAppear { session.appear(in: studio, phase: scenePhase) }
        .onDisappear { session.leave() }
        .onChange(of: scenePhase) { _, phase in session.changeScene(phase) }
        .onChange(of: signal) { before, after in
            if before.epoch != after.epoch || (!before.locked && after.locked) { session.privacyStop() }
            session.refresh()
        }
        .onReceive(events(UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in session.privacyStop() }
        .onReceive(events(AVAudioSession.interruptionNotification)) { note in
            if (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue {
                session.interrupted("Audio was interrupted. Resume when you’re ready.")
            }
        }
        .onReceive(events(AVAudioSession.routeChangeNotification)) { note in
            if (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt) == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                session.interrupted("The audio device disconnected. Check your output before resuming.")
            }
        }
        .onReceive(events(AVAudioSession.mediaServicesWereLostNotification).merge(with: events(AVAudioSession.mediaServicesWereResetNotification))) { _ in
            session.interrupted("Audio became unavailable. You can type a turn instead.")
        }
    }

    private func events(_ name: Notification.Name) -> AnyPublisher<Notification, Never> {
        NotificationCenter.default.publisher(for: name).receive(on: DispatchQueue.main).eraseToAnyPublisher()
    }

    private var phaseHeader: some View {
        VStack(spacing: 9) {
            if !type.isAccessibilitySize {
                ZStack {
                    LivingHalo(active: scenePhase == .active, engaged: !session.turns.canStart, tilt: 0)
                    Image(systemName: statusIcon).font(.system(size: 32, weight: .medium))
                        .foregroundStyle(Ink.accent).contentTransition(motion.glyph)
                        .allowsHitTesting(false)
                        .animation(motion.feedback, value: statusIcon)
                }.frame(width: 176, height: 114).accessibilityHidden(true)
            }
            Text(status).font(.title2.weight(.semibold)).tracking(-0.5).foregroundStyle(Ink.paper)
                .contentTransition(.opacity).animation(motion.feedback, value: status).accessibilityAddTraits(.isHeader)
            Text(verbatim: route).font(.subheadline).foregroundStyle(Ink.muted).textSelection(.enabled)
        }
        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 12).frame(maxWidth: .infinity)
        .listRowBackground(Color.clear).accessibilityElement(children: .combine)
    }

    private var route: String {
        guard let p = studio.routeProvider, let model = studio.routeModel else { return "Choose a provider and model in chat." }
        return "\(p.name) · \(model)\n\(p.host)"
    }

    private var status: String {
        switch session.turns.phase {
        case .stopped: return "Ready when you are"
        case .paused: return "Paused"
        case .listening:
            switch session.mic.phase {
            case .recording: return "Listening"
            case .finishing, .review: return "Finishing your turn"
            case .serverConsent: return "Choose speech service"
            default: return "Preparing microphone"
            }
        case .submitting: return "Sending your turn"
        case .waiting: return "Waiting for reply"
        case .speaking: return "Reading reply aloud"
        case .interrupting: return "Stopping playback"
        }
    }

    private var statusIcon: String {
        switch session.turns.phase {
        case .listening: return session.mic.phase == .recording ? "mic.fill" : "mic"
        case .speaking: return "speaker.wave.2"
        case .interrupting: return "speaker.slash"
        case .submitting: return "paperplane"
        case .waiting: return "hourglass"
        case .paused: return "pause.circle"
        case .stopped: return "waveform"
        }
    }

    @ViewBuilder private var controls: some View {
        if session.turns.canStart {
            Button {
                typing = false; session.start()
            } label: {
                ActionLabel(title: session.turns.phase == .paused ? "Resume hands-free" : "Start hands-free", icon: "mic.fill", filled: true)
            }.buttonStyle(.plain).accessibilityIdentifier("live-voice-start")
        } else {
            switch session.turns.phase {
            case .listening:
                switch session.mic.phase {
                case .serverConsent:
                    Text("On-device recognition is unavailable for this language. Apple may receive microphone audio to transcribe your turns. You can type instead.")
                    Button("Allow Apple speech for this session") { session.allowAppleSpeech() }
                case .recording:
                    Text(session.mic.onDevice ? "Recognizing on this iPhone. Pause briefly to finish your turn." : "Using Apple’s speech service. Pause briefly to finish your turn.").font(.footnote)
                    if !session.mic.text.isEmpty { Text(verbatim: session.mic.text).textSelection(.enabled) }
                    Button("Finish my turn now") { session.finishTurn() }
                default: EmptyView()
                }
            case .waiting, .speaking:
                Label("Microphone off", systemImage: "mic.slash").font(.footnote).foregroundStyle(Ink.muted)
                Button { session.interruptReply() } label: { Label("Interrupt reply", systemImage: "hand.raised") }
                    .accessibilityIdentifier("live-voice-interrupt")
            default: EmptyView()
            }
            Button { session.pause() } label: { Label("Pause conversation", systemImage: "pause.circle") }
                .accessibilityHint("Stops listening, reading, and any pending reply.")
        }
        if session.turns.phase != .stopped {
            Button("Stop session", role: .destructive) { typing = false; session.stop() }
                .accessibilityHint("Clears unsent input. Sent turns remain in this chat.")
        }
    }

    private var keyboard: some View {
        Section {
            if session.turns.canStart {
                TextField("Write a turn", text: $session.typed, axis: .vertical).lineLimit(2...8)
                    .focused($typing).accessibilityLabel("Typed turn").accessibilityIdentifier("live-voice-input")
                Button {
                    typing = false; session.sendTyped()
                } label: { Label("Send typed turn", systemImage: "arrow.up.circle") }
                    .disabled(session.typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("live-voice-send")
            } else {
                Button { session.pause(); typing = true } label: { Label("Pause and type instead", systemImage: "keyboard") }
            }
        } header: { Text("Keyboard") } footer: { Text("Typed turns use no microphone and replies stay on screen.") }
    }

    @ViewBuilder private var transcript: some View {
        Section {
            if !studio.locked, let thread = studio.thread, !thread.messages.isEmpty {
                ForEach(thread.messages) { row in
                    if row.role == .user || row.role == .assistant {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(row.role == .user ? "You" : "Assistant").font(.caption.weight(.semibold)).foregroundStyle(Ink.muted)
                            if !row.text.isEmpty { Text(verbatim: row.text).font(.body).textSelection(.enabled) }
                            if row.state == .writing { Text("Reply in progress…").font(.footnote).foregroundStyle(Ink.muted) }
                            if row.state == .failed || row.state == .stopped {
                                AssistantToolNote(row.note ?? "Reply ended.", icon: row.state == .failed ? "exclamationmark.triangle" : "stop.circle")
                            }
                        }.padding(.vertical, 2).accessibilityElement(children: .combine)
                    }
                }
            } else { AssistantToolNote("Sent turns and replies will appear here.", icon: "text.bubble") }
        } header: { Text("Chat transcript") } footer: {
            Text(studio.ephemeral ? "This is a temporary chat. Permuse does not save a voice recording." : "Sent turns are part of this chat’s history. Permuse does not save a voice recording.")
        }
    }

    // Streaming text redraws the transcript; only changes relevant to turn ownership drive the loop.
    private struct Signal: Equatable {
        let target: LiveVoiceDestination?, thread: UUID?, working: UUID?, last: UUID?, state: EntryState?
        let epoch: Int, locked: Bool, hasDraft: Bool, preparing: Bool
    }
    private var signal: Signal {
        let last = studio.thread?.messages.last
        return Signal(target: LiveVoiceDestination(studio), thread: studio.library.lastThread, working: studio.working,
                      last: last?.id, state: last?.state, epoch: studio.privacyEpoch, locked: studio.locked,
                      hasDraft: !studio.draft.isEmpty || studio.imageDraft != nil || studio.uploadDraft != nil, preparing: studio.preparingBrief)
    }
}
