import SwiftUI

extension ComposerShortcut {
    var label: String {
        switch self {
        case .photos: return "Attach photos"
        case .voice: return "Voice / expand draft"
        case .effort: return "Reasoning effort"
        case .favorites: return "Favorite models"
        }
    }
    var symbol: String {
        switch self {
        case .photos: return "photo"
        case .voice: return "waveform"
        case .effort: return "slider.horizontal.3"
        case .favorites: return "star"
        }
    }
}

struct ComposerSettings: View {
    @AppStorage("chat.shortcuts") private var shortcuts = ComposerShortcut.standard
    @AppStorage("chat.undoSend") private var undoSend = true

    private var visible: [ComposerShortcut] { ComposerShortcut.visible(shortcuts) }
    private func save(_ items: [ComposerShortcut]) { shortcuts = items.map(\.rawValue).joined(separator: ",") }

    var body: some View {
        List {
            Section {
                Toggle("Undo send", isOn: $undoSend).accessibilityIdentifier("undo-send-setting")
            } footer: {
                Text("Wait five seconds before sending a message from the chat composer. Tap Send now to skip the wait.")
            }
            Section {
                ForEach(visible) { item in
                    Button { save(visible.filter { $0 != item }) } label: {
                        HStack {
                            Image(systemName: "minus.circle.fill").foregroundStyle(.red)
                            Label(item.label, systemImage: item.symbol).foregroundStyle(Ink.paper)
                        }
                    }
                    .accessibilityLabel("Hide " + item.label)
                }
                .onMove { from, to in
                    var items = visible
                    items.move(fromOffsets: from, toOffset: to)
                    save(items)
                }
            } header: { Text("Visible shortcuts") } footer: {
                Text("Drag to reorder. The last visible shortcut sits beside Send. The others sit beside Chat tools.")
            }
            let hidden = ComposerShortcut.allCases.filter { !visible.contains($0) }
            if !hidden.isEmpty {
                Section("Available") {
                    ForEach(hidden) { item in
                        Button { save(visible + [item]) } label: {
                            Label(item.label, systemImage: "plus.circle.fill")
                        }.accessibilityLabel("Show " + item.label)
                    }
                }
            }
            Button("Reset shortcuts") { shortcuts = ComposerShortcut.standard }
        }
        .environment(\.editMode, .constant(.active))
        .folioForm().navigationTitle("Customize composer").navigationBarTitleDisplayMode(.inline)
    }
}

struct FavoriteModelActions: View {
    @EnvironmentObject private var studio: Studio
    var done: () -> Void = {}

    var body: some View {
        ForEach(studio.library.providers) { provider in
            ForEach(provider.favorites ?? [], id: \.self) { model in
                let current = studio.routeProvider?.id == provider.id && studio.routeModel == model
                Button {
                    do {
                        try studio.switchToFavorite(ChatRoute(providerID: provider.id, providerName: provider.name, model: model))
                        done()
                    } catch { studio.notice = error.localizedDescription }
                } label: {
                    Label(provider.name + " · " + model, systemImage: current ? "checkmark" : "star")
                }
                .disabled(current || studio.working != nil || !studio.pendingPhotoImports.isEmpty)
                .accessibilityIdentifier("switch-favorite-" + model)
            }
        }
    }
}

/// No request or location lookup starts until the hold expires. The composer
/// remains the source of truth, including its normal draft autosave.
struct PendingChatSend: Identifiable {
    let id = UUID()
    let queued: Bool
    let target: LiveVoiceDestination
    let draftID: UUID
    let turn: Turn
    let effort: ReasoningEffort?
    let history: [Entry]
    let instructions: String
    let location: Bool

    @MainActor init?(_ studio: Studio, queued: Bool) {
        guard studio.canSend, let destination = LiveVoiceDestination(studio) else { return nil }
        self.queued = queued
        target = destination
        draftID = studio.draftSession
        turn = Turn(role: .user, content: studio.draft, images: studio.draftPhotos, file: studio.uploadDraft)
        effort = studio.reasoningEffort
        history = studio.includedHistory
        instructions = studio.includeInstructions ? studio.turnInstructions : ""
        location = studio.autoLocationEnabled
    }

    @MainActor func matches(_ studio: Studio) -> Bool {
        guard let now = PendingChatSend(studio, queued: queued) else { return false }
        return now.target == target && now.draftID == draftID && now.turn == turn && now.history == history &&
            now.effort == effort && now.instructions == instructions && now.location == location
    }
}

struct UndoSendBar: View {
    let pending: PendingChatSend
    let undo: () -> Void
    let commit: () -> Void
    @State private var remaining = 5
    @State private var countdownStart = Date.timeIntervalSinceReferenceDate
    @AppMotion private var motion
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(pending.turn.content.isEmpty ? "Attachment" : pending.turn.content)
                .lineLimit(2).foregroundStyle(Ink.muted).font(.subheadline)
            HStack {
                Button("Undo", systemImage: "arrow.uturn.backward", action: undo)
                    .accessibilityIdentifier("undo-send").frame(minHeight: 44)
                Spacer(minLength: 4)
                Text("\(remaining)s").monospacedDigit().foregroundStyle(Ink.muted)
                    .contentTransition(motion.reduced ? .identity : .numericText(countsDown: true))
                    .animation(motion.feedback, value: remaining)
                    .frame(minWidth: 38, minHeight: 38)
                    .background {
                        if !type.isAccessibilitySize && !motion.reduced {
                            MotionClock(running: true) { time in
                                let fraction = 1 - min(1, max(0, (time - countdownStart) / 5))
                                ZStack {
                                    Circle().strokeBorder(Ink.line, lineWidth: 2)
                                    Circle().inset(by: 1).trim(from: 0, to: fraction)
                                        .stroke(Ink.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                                        .rotationEffect(.degrees(-90))
                                }.opacity(time == 0 ? 0 : 1)
                            }
                        }
                    }
                Button("Send now", action: commit)
                    .accessibilityIdentifier("send-now").frame(minHeight: 44)
            }.font(.subheadline.weight(.semibold))
        }
        .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 4)
        .floating(24, prominent: true)
        .task(id: pending.id) {
            countdownStart = Date.timeIntervalSinceReferenceDate
            for second in (1...5).reversed() {
                remaining = second
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
            if !Task.isCancelled { commit() }
        }
    }
}

struct FollowUpQueue: View {
    @EnvironmentObject private var studio: Studio
    @Environment(\.dismiss) private var dismiss
    let threadID: UUID
    @State private var editing: QueuedPrompt?

    var body: some View {
        NavigationStack {
            List {
                if studio.thread?.id == threadID {
                    Section {
                        ForEach(studio.followUps) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: item.text).lineLimit(4)
                                HStack {
                                    Button("Edit") { editing = item }
                                    Spacer()
                                    Button("Move to draft") {
                                        if studio.loadFollowUp(item.id) { dismiss() }
                                    }.disabled(!studio.draft.isEmpty || !studio.draftPhotos.isEmpty ||
                                               studio.uploadDraft != nil || !studio.pendingPhotoImports.isEmpty)
                                }.buttonStyle(.borderless).font(.subheadline).frame(minHeight: 44)
                            }
                        }
                        .onDelete { offsets in
                            var items = studio.followUps
                            items.remove(atOffsets: offsets)
                            studio.updateFollowUps(items)
                        }
                        .onMove { offsets, next in
                            var items = studio.followUps
                            items.move(fromOffsets: offsets, toOffset: next)
                            studio.updateFollowUps(items)
                        }
                    } footer: {
                        Text("The queue is paused while you review it. Move a prompt into an empty draft to send it yourself. Swipe left to delete.")
                    }
                }
            }
            .folioForm().navigationTitle("Message queue").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { EditButton() }
            }
            .sheet(item: $editing) { item in
                QueueEditor(item: item) { updated in
                    guard studio.thread?.id == threadID, let i = studio.followUps.firstIndex(where: { $0.id == updated.id }) else { return }
                    var items = studio.followUps
                    items[i] = updated
                    if studio.updateFollowUps(items) { editing = nil }
                }
            }
            .onChange(of: studio.library.lastThread) { _, _ in dismiss() }
            .onChange(of: studio.privacyEpoch) { _, _ in dismiss() }
        }
        .privacySensitive()
    }
}

private struct QueueEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var item: QueuedPrompt
    let save: (QueuedPrompt) -> Void

    var body: some View {
        NavigationStack {
            TextEditor(text: $item.text).padding().navigationTitle("Edit queued message")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { save(item) }
                            .disabled(item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || item.text.utf8.count > 100_000)
                    }
                }
        }
    }
}
