import SwiftUI

/// Only an allowlisted action can wait for PrivacyGate, never a URL or caller-provided data.
@MainActor final class ShortcutInbox: ObservableObject {
    @Published var pending: WidgetRoute?
}

enum WidgetChats {
    static func list(_ threads: [ChatThread], protected: Set<UUID>, favorites: Bool) -> [ChatThread] {
        threads.filter { thread in
            if let project = thread.project, protected.contains(project) { return false }
            if let deadline = thread.expiresAt, deadline <= Date() { return false }
            return !favorites || thread.pinned == true
        }.sorted { $0.updated > $1.updated }
    }
}

/// Mounted only inside the unlocked workspace. No URL can dictate a destination ID,
/// start recording, import content, overwrite an existing draft or initiate a send.
struct WorkspaceSurfaces: ViewModifier {
    @EnvironmentObject private var studio: Studio
    @EnvironmentObject private var inbox: ShortcutInbox
    @Environment(\.scenePhase) private var phase
    @State private var panel: WidgetRoute?
    @State private var temporary: TemporarySession?
    @State private var choice: Choice?
    let closeDrawer: () -> Void

    private enum Choice { case chat(UUID, Bool), draft(String) }
    private let prompts = ["Summarize these notes in three bullets:\n", "Help me plan my day:\n",
                           "Explain this in simple terms:\n", "Draft a friendly reply to:\n"]

    func body(content: Content) -> some View {
        content
            .onChange(of: phase == .active ? inbox.pending : nil, initial: true) { _, action in
                guard let action else { return }
                inbox.pending = nil
                guard available, panel == nil, temporary == nil, studio.assistantSheet == nil else { return }
                closeDrawer()
                switch action {
                case .generation:
                    if let id = studio.working, chats(false).contains(where: { $0.id == id }) { studio.requestOpen(id) }
                case .images: studio.tab = .images
                case .voice, .camera:
                    guard studio.library.lastThread == nil || chats(false).contains(where: { $0.id == studio.library.lastThread }) else { return }
                    studio.tab = .chat
                    if action == .voice { studio.showAssistant(.voice) } else { panel = .camera }
                case .temporary: temporary = TemporarySession(parent: studio)
                case .favorite, .recent, .prompt: panel = action
                }
            }
            .sheet(item: $panel, onDismiss: applyChoice) { action in
                NavigationStack {
                    if action == .camera {
                        MediaCaptureTools { panel = nil }
                    } else {
                        picker(action).navigationTitle(action.label).toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Close") { panel = nil } }
                        }
                    }
                }.privacySensitive()
            }
            .fullScreenCover(item: $temporary) { session in
                NavigationStack { TemporaryRoom(studio: session.studio) { temporary = nil } }
            }
    }

    private var available: Bool {
        phase == .active && !studio.locked && !studio.ephemeral && !studio.recoveryNeeded && !studio.showDraftSwitchConfirmation
    }

    private func chats(_ favorites: Bool) -> [ChatThread] {
        WidgetChats.list(studio.visibleThreads, protected: studio.projectPrivacy.protectedProjects, favorites: favorites)
    }

    private func picker(_ action: WidgetRoute) -> some View {
        List {
            if action == .prompt {
                Section {
                    ForEach(prompts, id: \.self) { prompt in
                        Button(prompt.trimmingCharacters(in: .newlines)) { choice = .draft(prompt); panel = nil }
                    }
                } footer: { Text("Starts a new draft for you to review before sending.") }
            } else {
                let favorites = action == .favorite
                let threads = chats(favorites)
                if threads.isEmpty {
                    ContentUnavailableView(favorites ? "Pin a chat to see it here" : "No recent chats", systemImage: action.symbol)
                }
                ForEach(threads) { thread in
                    Button { choice = .chat(thread.id, favorites); panel = nil } label: {
                        VStack(alignment: .leading) {
                            Text(verbatim: thread.title).lineLimit(2)
                            Text(thread.updated, style: .relative).font(.caption).foregroundStyle(Ink.muted)
                        }
                    }
                }
            }
        }.folioForm()
    }

    private func applyChoice() {
        defer { choice = nil }
        guard available, let choice else { return }
        switch choice {
        case let .chat(id, favorites):
            guard chats(favorites).contains(where: { $0.id == id }) else { return }
            studio.requestOpen(id)
        case let .draft(text):
            studio.requestNewChat { [weak studio] in
                guard let studio, !studio.ephemeral, !studio.locked, !studio.recoveryNeeded,
                      studio.library.lastThread == nil, studio.draft.isEmpty else { return }
                studio.draft = text
            }
        }
    }
}

extension WidgetRoute: Identifiable { var id: String { rawValue } }
