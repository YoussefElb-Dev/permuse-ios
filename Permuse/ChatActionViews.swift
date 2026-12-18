import SwiftUI

enum ChatLongPressAction: String, CaseIterable, Identifiable {
    case menu
    case reply
    case quote
    case copy

    var id: String { rawValue }

    func isAvailable(for entry: Entry) -> Bool {
        guard entry.state != .writing else { return false }
        switch self {
        case .menu: return false
        case .reply: return true
        case .quote: return entry.text.contains { !$0.isWhitespace }
        case .copy: return !entry.text.isEmpty
        }
    }

    var title: String {
        switch self {
        case .menu: return "Show action menu"
        case .reply: return "Reply"
        case .quote: return "Quote in reply"
        case .copy: return "Copy message"
        }
    }

    var symbol: String {
        switch self {
        case .menu: return "ellipsis"
        case .reply: return "arrowshape.turn.up.left"
        case .quote: return "quote.bubble"
        case .copy: return "doc.on.doc"
        }
    }
}

struct ChatMessageLongPressModifier<MenuItems: View>: ViewModifier {
    let quickAction: (() -> Void)?
    let menuItems: () -> MenuItems

    @ViewBuilder func body(content: Content) -> some View {
        if let quickAction {
            HStack(alignment: .top, spacing: 0) {
                content
                    .contentShape(Rectangle())
                    .onLongPressGesture(minimumDuration: 0.45, perform: quickAction)
                Menu { menuItems() } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(Ink.muted)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Message actions")
                .accessibilityIdentifier("message-actions")
            }
        } else {
            content.contextMenu { menuItems() }
        }
    }
}

struct ChatActivityStatusView: View {
    let title: String
    var streaming = false
    @ReadingPreferences private var style
    @AppMotion private var motion

    var body: some View {
        HStack(spacing: 6) {
            if !style.streamingEffects || motion.reduced {
                Image(systemName: streaming ? "waveform" : "clock").accessibilityHidden(true)
            } else if streaming {
                Image(systemName: "waveform").accessibilityHidden(true)
            } else {
                ProgressView().controlSize(.mini).tint(Ink.accent)
            }
            Text(verbatim: title)
                .font(.caption)
                .foregroundStyle(Ink.muted)
                .lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }
}
enum ReadingFollowUp: String, CaseIterable {
    case simpler = "Simplify"
    case example = "Show an example"
    case next = "Next steps"
    case tests = "Add tests"

    var prompt: String {
        switch self {
        case .simpler: return "Explain that more simply, without jargon."
        case .example: return "Can you show me a concrete example?"
        case .next: return "What should I do next, in order?"
        case .tests: return "Write tests for that code, including edge cases."
        }
    }

    static func choices(for entry: Entry) -> [Self] {
        guard entry.role == .assistant, entry.state == .complete, entry.text.contains(where: { !$0.isWhitespace }) else { return [] }
        return [entry.text.contains("```") || entry.text.contains("~~~") ? .tests : .next, .example, .simpler]
    }
}

struct ReadingFollowUpChips: View {
    let entry: Entry
    let threadID: UUID
    let focus: () -> Void
    @EnvironmentObject private var studio: Studio
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        if studio.draft.isEmpty && studio.draftPhotos.isEmpty && studio.uploadDraft == nil {
            if type.isAccessibilitySize {
                VStack(alignment: .leading) { chips }
            } else {
                ScrollView(.horizontal, showsIndicators: false) { HStack { chips } }
                    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            }
        }
    }

    private var chips: some View {
        ForEach(ReadingFollowUp.choices(for: entry), id: \.self) { suggestion in
            Button {
                guard !studio.locked, studio.working == nil, studio.draft.isEmpty,
                      studio.thread?.id == threadID, studio.thread?.messages.last?.id == entry.id else { return }
                studio.draft = suggestion.prompt
                focus()
            } label: {
                Text(suggestion.rawValue).font(.subheadline).foregroundStyle(Ink.accent)
                    .padding(.horizontal, 12).padding(.vertical, 7).background(Ink.surface, in: Capsule())
                    .frame(minHeight: 44)
            }.buttonStyle(Press()).accessibilityHint("Add to your draft for review. Does not send.")
        }
    }
}
