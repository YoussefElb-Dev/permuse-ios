import SwiftUI
import UIKit

/// A system button gives the drawer chrome and VoiceOver the same 44-point hit target,
/// including on older versions of SwiftUI while the panel is translated.
private struct DrawerDismissButton: UIViewRepresentable {
    let close: () -> Void

    final class Coordinator: NSObject {
        var close: () -> Void
        init(_ close: @escaping () -> Void) { self.close = close }
        @objc func dismissDrawer() { close() }
    }

    func makeCoordinator() -> Coordinator { Coordinator(close) }

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .system)
        let symbol = UIImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        button.setImage(UIImage(systemName: "xmark", withConfiguration: symbol), for: .normal)
        button.tintColor = UIColor(Ink.paper)
        button.accessibilityLabel = "Close sidebar"
        button.accessibilityIdentifier = "drawer-close"
        button.addTarget(context.coordinator, action: #selector(Coordinator.dismissDrawer), for: .touchUpInside)
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) { context.coordinator.close = close }
}

struct WorkspaceDrawer: View {
    @EnvironmentObject private var studio: Studio
    @State private var query = ""
    @FocusState private var searching: Bool
    @AppMotion private var motion
    let interactive: Bool
    let close: () -> Void
    let navigate: (Studio.Tab) -> Void

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var matches: [ChatThread] {
        studio.visibleThreads.filter { t in
            term.isEmpty || t.title.localizedCaseInsensitiveContains(term) || ModelName.matches(t.route.model, query: term) || t.messages.contains { $0.text.localizedCaseInsensitiveContains(term) }
        }.sorted { $0.updated > $1.updated }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Seal(size: 25, tint: WorkspaceAppearance.shared.theme.scheme == .dark ? nil : Ink.paper)
                Text("Permuse").font(.title3.weight(.semibold)).tracking(-0.5)
                    .foregroundStyle(Ink.paper).lineLimit(1).minimumScaleFactor(0.7)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                DrawerDismissButton(close: close)
                    .frame(width: 44, height: 44)
                    .background { Color.clear.floatingCircle().allowsHitTesting(false).accessibilityHidden(true) }
            }
            .padding(.top, 4)

            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass").font(.subheadline).foregroundStyle(Ink.muted)
                TextField("Search chats", text: $query)
                    .focused($searching)
                    .submitLabel(.search)
                    .onSubmit { searching = false }
                    .accessibilityIdentifier("drawer-search")
                if !query.isEmpty {
                    Button { withAnimation(motion.feedback) { query = "" } } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Ink.muted)
                            .frame(width: 44, height: 44)
                            .contentTransition(motion.glyph)
                    }
                    .accessibilityLabel("Clear search")
                    .transition(motion.appear)
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, query.isEmpty ? 12 : 2)
            .frame(minHeight: 44)
            .background(Ink.paper.opacity(0.07), in: Capsule())

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    let items = matches
                    if term.isEmpty {
                        VStack(spacing: 0) {
                            nav("Images", "photo.on.rectangle", .images).accessibilityIdentifier("drawer-images")
                            nav("Explore", "square.grid.2x2", .explore).accessibilityIdentifier("drawer-explore")
                            nav("Library", "books.vertical", .library).accessibilityIdentifier("drawer-library")
                            nav("Providers", "slider.horizontal.3", .providers).accessibilityIdentifier("drawer-providers")
                        }
                        Divider().overlay(Ink.line).padding(.vertical, 8)
                    }
                    if items.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(term.isEmpty ? "Recents" : "No matching chats")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(Ink.paper)
                            Text(term.isEmpty ? "Your conversations will appear here." : "Try another title, model, or message.")
                                .font(.footnote).foregroundStyle(Ink.muted)
                        }.padding(8)
                    } else {
                        conversationRows(items)
                    }
                }
                .padding(.horizontal, 2)
                .padding(.bottom, 12)
            }
            .scrollDismissesKeyboard(.interactively)

            if !searching {
                Button { studio.requestNewChat { close() } } label: {
                    Label("New chat", systemImage: "square.and.pencil")
                        .font(.body.weight(.semibold)).foregroundStyle(Ink.canvas)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .padding(.horizontal, 12)
                        .background(Ink.paper, in: Capsule())
                }
                .accessibilityIdentifier("drawer-new-chat")
                .padding(.bottom, 6)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .frame(maxHeight: .infinity, alignment: .top)
        .buttonStyle(Press())
        .foregroundStyle(Ink.paper)
        .accessibilityAction(.escape, close)
        .onChange(of: interactive) { _, ready in if !ready { searching = false } }
        .animation(motion.feedback, value: studio.library.lastThread)
    }

    private func nav(_ title: String, _ symbol: String, _ tab: Studio.Tab) -> some View {
        Button { navigate(tab) } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 18, weight: .medium)).foregroundStyle(Ink.paper).frame(width: 24)
                Text(title).font(.body.weight(.medium)).foregroundStyle(Ink.paper)
                Spacer()
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 44)
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Ink.muted)
            .accessibilityAddTraits(.isHeader)
            .padding(.leading, 8)
            .padding(.top, 10)
            .padding(.bottom, 4)
    }

    @ViewBuilder private func conversationRows(_ items: [ChatThread]) -> some View {
        let grouped = term.isEmpty
        let pinned = grouped ? items.filter { $0.pinned == true } : []
        let remaining = grouped ? items.filter { $0.pinned != true } : items
        ForEach(pinned + remaining) { t in
            if t.id == pinned.first?.id { heading("Pinned") }
            if t.id == remaining.first?.id { heading(grouped ? "Recents" : "Matches") }
            conversationRow(t)
        }
    }

    private func conversationRow(_ t: ChatThread) -> some View {
        let active = studio.library.lastThread == t.id
        return HStack(spacing: 0) {
            Button { guard interactive else { return }; studio.requestOpen(t.id) { close() } } label: {
                HStack(spacing: 11) {
                    if active { Circle().fill(Ink.accent).frame(width: 6, height: 6) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.title).font(.body.weight(.medium)).foregroundStyle(Ink.paper).lineLimit(1)
                        Text(ModelName.display(t.route.model)).font(.caption).foregroundStyle(Ink.muted).lineLimit(1)
                        let unread = studio.unreadCount(in: t.id)
                        if unread > 0 {
                            Text(unread == 1 ? "1 new message" : "\(unread) new messages")
                                .font(.caption2.weight(.semibold)).foregroundStyle(Ink.accent)
                                .accessibilityIdentifier("unread-\(t.id.uuidString)")
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(minHeight: 44)
            }
            .accessibilityIdentifier("drawer-thread-" + t.id.uuidString)

            Button { guard interactive else { return }; studio.togglePin(t.id) } label: {
                Image(systemName: t.pinned == true ? "pin.fill" : "pin")
                    .font(.subheadline)
                    .foregroundStyle(t.pinned == true ? Ink.accent : Ink.muted)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .contentTransition(motion.glyph)
                    .animation(motion.feedback, value: t.pinned)
            }
            .accessibilityLabel(t.pinned == true ? "Unpin chat" : "Pin chat")
            .accessibilityIdentifier("drawer-pin-" + t.id.uuidString)
            .accessibilityValue(t.title)
        }
        .padding(.leading, 8)
        .background(active ? Ink.paper.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
