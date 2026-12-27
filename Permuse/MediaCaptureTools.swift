import AVFoundation
import Combine
import SwiftUI
import UIKit
import VisionKit

@MainActor struct MediaCaptureTools: View {
    @EnvironmentObject private var studio: Studio
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var images = MediaCaptureImages()
    @StateObject private var voice = MediaCaptureDictation()
    @State private var draftError: String?
    @State private var confirmReplace = false
    @State private var photoTarget: ChatPhotoImportTarget?
    let close: () -> Void

    @State private var openCameraOnAppear: Bool
    init(startWithCamera: Bool = false, close: @escaping () -> Void) {
        self.close = close
        _openCameraOnAppear = State(initialValue: startWithCamera)
    }

    var body: some View {
        List {
            if let progress = images.progress {
                Section { ProgressView(progress); Button("Cancel", role: .cancel) { discard() } }
            } else if let photo = images.photo {
                photoReview(photo)
            } else if let scan = images.scan {
                pageSelection(count: scan.pageCount)
            } else if !images.readPages.isEmpty {
                textReview("Scanned text", source: "Pages: " + images.readPages.map { String($0) }.joined(separator: ", "), text: $images.text)
            } else if voice.phase == .idle {
                actions
            } else {
                dictation
            }
            if let message = draftError ?? images.message ?? voice.message {
                Section { Label { Text(verbatim: message) } icon: { Image(systemName: "info.circle") } }
            }
        }.folioForm()
        .onAppear {
            guard openCameraOnAppear else { return }
            openCameraOnAppear = false
            startPhoto()
        }
        .navigationTitle("Camera, scan & voice")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { discard(); close() } } }
        .fullScreenCover(item: $images.sheet) { presented in
            MediaCaptureController(kind: presented.kind) { images.receive($0, from: presented) }
                .ignoresSafeArea()
        }
        .confirmationDialog("Replace the first photo in your draft?", isPresented: $confirmReplace, titleVisibility: .visible) {
            Button("Replace first draft photo", role: .destructive) { attachPhoto() }
            Button("Cancel", role: .cancel) {}
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: images.presentWhenActive(); voice.startWhenActive()
            case .inactive: voice.interrupt()
            case .background: discard()
            @unknown default: break
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { note in
            if (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue { voice.interrupt() }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { note in
            if (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt) == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { voice.interrupt() }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereResetNotification)) { _ in voice.interrupt() }
        .onDisappear {
            // Presenting the full-screen camera can itself hide this view.
            if images.sheet == nil { discard() }
        }
    }

    private var actions: some View {
        Group {
            Section {
                Button { startPhoto() } label: { Label("Take a photo", systemImage: "camera") }
                Button { discard(); images.open(.scan) } label: { Label("Scan document pages", systemImage: "doc.viewfinder") }
            } header: { Text("Camera") } footer: {
                Text("Review a photo or choose pages to read on this iPhone. Captures aren’t added to Photos. Scan up to \(MediaCaptureOCR.maxScanPages) pages at a time.")
            }
            Section {
                Button { discard(); voice.begin() } label: { Label("Dictate text", systemImage: "mic") }
            } header: { Text("Voice") } footer: {
                Text("Dictate for up to one minute, then edit the words. When on-device recognition is unavailable, you’ll be asked before using Apple’s speech service.")
            }
            Section { Text("Nothing is added to your draft until you choose Add. Leaving this screen or backgrounding Permuse discards the preview.").font(.footnote).foregroundStyle(.secondary) }
        }
    }

    private func photoReview(_ jpeg: Data) -> some View {
        Section("Photo preview") {
            if let image = UIImage(data: jpeg) {
                Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 360)
                    .accessibilityLabel("Captured photo")
                Button(studio.availablePhotoSlots > 0 ? "Add photo to draft" : "Replace first draft photo…") {
                    if studio.availablePhotoSlots > 0 { attachPhoto() } else { confirmReplace = true }
                }
            } else { Text("The photo preview could not be opened.") }
            Button("Discard photo", role: .destructive) { discard() }
        }
    }

    private func pageSelection(count: Int) -> some View {
        Group {
            Section {
                ForEach(0..<count, id: \.self) { i in
                    Toggle("Page \(i + 1)", isOn: Binding(get: { images.selected.contains(i) }, set: { chosen in
                        if chosen { images.selected.insert(i) } else { images.selected.remove(i) }
                    }))
                    .disabled(!images.selected.contains(i) && images.selected.count >= MediaCaptureOCR.maxSelectedPages)
                }
            } header: { Text("Choose pages to read") } footer: {
                Text("Page numbers follow the scan order. Only chosen pages are read, up to \(MediaCaptureOCR.maxSelectedPages) pages and 60 KB of text.")
            }
            Section {
                Button("Read chosen pages (\(images.selected.count))") { images.readSelection() }.disabled(images.selected.isEmpty)
                Button("Discard scan", role: .destructive) { discard() }
            }
        }
    }

    @ViewBuilder private var dictation: some View {
        switch voice.phase {
        case .idle: EmptyView()
        case .serverConsent:
            Section("Speech recognition") {
                Text("On-device recognition is unavailable for your current language. Apple may receive and process microphone audio for this dictation. Permuse does not save a recording.")
                Button("Allow Apple speech service and record") { voice.begin(allowServer: true) }
                Button("Cancel", role: .cancel) { discard() }
            }
        case .permissions:
            Section { ProgressView("Waiting for access…"); Button("Cancel", role: .cancel) { discard() } }
        case .recording, .finishing:
            Section(voice.phase == .recording ? "Listening" : "Finishing transcription") {
                Text(voice.onDevice ? "Recognizing on this iPhone." : "Using Apple’s speech service. Audio may be sent to Apple.").font(.footnote)
                if !voice.text.isEmpty { Text(verbatim: voice.text).textSelection(.enabled) }
                if voice.phase == .recording { Button("Stop and review") { voice.stop() } } else { ProgressView() }
                Button("Cancel and discard", role: .destructive) { discard() }
            }
        case .review:
            textReview("Transcription", source: voice.onDevice ? "Recognized on this iPhone." : "Recognized with Apple’s speech service.", text: $voice.text)
        }
    }

    private func textReview(_ title: String, source: String, text: Binding<String>) -> some View {
        Section {
            Text(verbatim: source).font(.footnote).foregroundStyle(.secondary)
            TextEditor(text: text).frame(minHeight: 180).accessibilityLabel("Editable \(title)")
            Button("Add text to draft") {
                do { try studio.appendDeviceText(text.wrappedValue); discard(); close() }
                catch { draftError = error.localizedDescription }
            }.disabled(text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Discard text", role: .destructive) { discard() }
        } header: { Text(verbatim: title) } footer: { Text("Select and edit the text above. Add appends it to your existing draft.") }
    }

    private func startPhoto() {
        discard()
        do {
            photoTarget = try ChatPhotoImportTarget(studio: studio)
            images.open(.photo)
        } catch { draftError = error.localizedDescription }
    }

    private func attachPhoto() {
        guard let photo = images.photo else { return }
        guard !studio.locked, studio.library.lastThread == nil || studio.thread != nil else {
            draftError = "Unlock the conversation before adding to this draft."
            return
        }
        do {
            guard let photoTarget, try ChatPhotoImportTarget(studio: studio) == photoTarget else {
                throw LocalFailure("The draft changed while the camera was open. Return to chat and take the photo again.")
            }
            if photoTarget.remaining > 0 {
                try photoTarget.append([photo], to: studio)
            } else {
                try DraftPhotoLayout.replaceFirst(with: photo, in: studio)
            }
        }
        catch { draftError = error.localizedDescription; return }
        discard(); close()
    }

    private func discard() {
        images.reset(); voice.reset(); draftError = nil; confirmReplace = false; photoTarget = nil
    }
}
