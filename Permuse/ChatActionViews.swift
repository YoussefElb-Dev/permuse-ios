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

    var body: some View {
        HStack(spacing: 6) {
            if streaming {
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
