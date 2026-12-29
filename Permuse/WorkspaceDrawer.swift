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

private struct DrawerRowFramesKey: PreferenceKey {
    static var defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

private struct DrawerViewportFrameKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next != .zero { value = next }
    }
}

private struct GlassDeleteCapsule: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder func body(content: Content) -> some View {
        let strength = WorkspaceAppearance.shared.glassStrength
        let red = Color(uiColor: .systemRed)
        if opaque || contrast == .increased || strength == 0 {
            content
                .background(red, in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(contrast == .increased ? Color.white.opacity(0.9) : Color.white.opacity(0.22), lineWidth: contrast == .increased ? 1.5 : 0.8)
                        .allowsHitTesting(false)
                }
        } else {
            #if compiler(>=6.2)
            if #available(iOS 26, *) {
                let glass = Glass.regular.tint(red.opacity(1 - strength * 0.16)).interactive()
                content.glassEffect(glass, in: Capsule())
            } else {
                fallback(content, red: red)
            }
            #else
            fallback(content, red: red)
            #endif
        }
    }

    private func fallback(_ content: Content, red: Color) -> some View {
        let strength = WorkspaceAppearance.shared.glassStrength
        return content
            .background {
                Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay {
                        Capsule().fill(
                            LinearGradient(
                                colors: [red.opacity(0.94 - strength * 0.08), red.opacity(0.80 - strength * 0.10)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    }
            }
            .overlay {
                Capsule()
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.42), Color.white.opacity(0.10), Color.white.opacity(0.24)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.85
                    )
                    .allowsHitTesting(false)
            }
            .shadow(color: red.opacity(0.28), radius: 6, y: 2)
    }
}

struct WorkspaceDrawer: View {
    private static let deleteActionWidth: CGFloat = 88
    private static let rowRadius: CGFloat = 16

    @EnvironmentObject private var studio: Studio
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.layoutDirection) private var direction
    @State private var query = ""
    @FocusState private var searching: Bool
    @State private var deleteID: UUID?
    @State private var revealedID: UUID?
    @State private var draggingID: UUID?
    @State private var dragOffset: CGFloat = 0
    @State private var suppressedTapID: UUID?
    @State private var viewportFrame: CGRect = .zero
    @State private var rowFrames: [UUID: CGRect] = [:]
    @GestureState private var rowDragActive = false
    @AppMotion private var motion
    let interactive: Bool
    let close: () -> Void
    let navigate: (Studio.Tab) -> Void
    var onVisibleRowFramesChange: ([CGRect]) -> Void = { _ in }

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var matches: [ChatThread] {
        studio.visibleThreads.filter { t in
            term.isEmpty || t.title.localizedCaseInsensitiveContains(term) || ModelName.matches(t.route.model, query: term) || t.messages.contains { $0.text.localizedCaseInsensitiveContains(term) }
        }.sorted { $0.updated > $1.updated }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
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

            HStack(spacing: Space.sm) {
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
            .padding(.leading, Space.md)
            .padding(.trailing, query.isEmpty ? 12 : 2)
            .frame(minHeight: 44)
            .background(Ink.controlSurface, in: Capsule())
            .overlay {
                Capsule().strokeBorder(searching ? Ink.focusRing : .clear, lineWidth: 1.25)
                    .animation(motion.feedback, value: searching).allowsHitTesting(false)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: Space.xs) {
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
                        VStack(alignment: .leading, spacing: Space.sm) {
                            Text(term.isEmpty ? "Recents" : "No matching chats")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(Ink.paper)
                            Text(term.isEmpty ? "Your conversations will appear here." : "Try another title, model, or message.")
                                .font(.footnote).foregroundStyle(Ink.muted)
                        }.padding(Space.md)
                    } else {
                        conversationRows(items)
                    }
                }
                .padding(.horizontal, 2)
                .padding(.bottom, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(key: DrawerViewportFrameKey.self, value: proxy.frame(in: .named("workspace")))
                }
            }
            .onPreferenceChange(DrawerViewportFrameKey.self) { frame in
                viewportFrame = frame
                publishVisibleRowFrames()
            }
            .onPreferenceChange(DrawerRowFramesKey.self) { frames in
                rowFrames = frames
                publishVisibleRowFrames()
            }

            if !searching {
                Button { studio.requestNewChat { close() } } label: {
                    Label("New chat", systemImage: "square.and.pencil")
                        .font(.body.weight(.semibold)).foregroundStyle(Ink.canvas)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .padding(.horizontal, 12)
                        .background(Ink.paper, in: Capsule())
                }
                .accessibilityIdentifier("drawer-new-chat")
                .padding(.bottom, Space.sm)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .frame(maxHeight: .infinity, alignment: .top)
        .buttonStyle(Press())
        .foregroundStyle(Ink.paper)
        .accessibilityAction(.escape, close)
        .onChange(of: interactive) { _, ready in
            if !ready {
                searching = false
                closeReveal()
            }
            publishVisibleRowFrames()
        }
        .onChange(of: query) { _, _ in closeReveal() }
        .onChange(of: matches.map(\.id)) { _, ids in
            if let revealedID, !ids.contains(revealedID) { closeReveal() }
            publishVisibleRowFrames()
        }
        .onChange(of: rowDragActive) { _, active in
            if !active {
                let currentID = draggingID
                DispatchQueue.main.async {
                    if draggingID != nil && draggingID == currentID {
                        withAnimation(motion.feedback) {
                            draggingID = nil
                            dragOffset = 0
                        }
                        if suppressedTapID == currentID { suppressedTapID = nil }
                    }
                }
            }
        }
        .onDisappear { onVisibleRowFramesChange([]) }
        .animation(motion.feedback, value: studio.library.lastThread)
        .confirmationDialog(
            "Delete this conversation?",
            isPresented: Binding(get: { deleteID != nil }, set: { if !$0 { deleteID = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete conversation", role: .destructive) {
                if let id = deleteID {
                    closeReveal()
                    studio.moveToRecentlyDeleted(id)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Move to Recently Deleted. It stays on this phone until you restore or permanently delete it.")
        }
    }

    private func nav(_ title: String, _ symbol: String, _ tab: Studio.Tab) -> some View {
        Button { guard interactive else { return }; closeReveal(); navigate(tab) } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 18, weight: .medium)).foregroundStyle(Ink.paper).frame(width: 24)
                Text(title).font(.body.weight(.medium)).foregroundStyle(Ink.paper)
                Spacer()
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Ink.paper)
            .accessibilityAddTraits(.isHeader)
            .padding(.leading, Space.md)
            .padding(.top, Space.sm)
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
        let leadingSign: CGFloat = direction == .rightToLeft ? -1 : 1
        let isRevealed = revealedID == t.id
        let currentReveal: CGFloat = {
            if draggingID == t.id { return dragOffset }
            return isRevealed ? Self.deleteActionWidth : 0
        }()

        let revealProgress = min(max(currentReveal / Self.deleteActionWidth, 0), 1)

        return ZStack(alignment: .trailing) {
            if currentReveal > 0.5 {
                Button(role: .destructive) {
                    guard interactive, studio.canManageConversations else { return }
                    closeReveal()
                    deleteID = t.id
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: "trash.fill")
                            .font(.system(size: 14, weight: .semibold))
                        Text("Delete")
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(minWidth: 74, minHeight: 44)
                    .modifier(GlassDeleteCapsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!studio.canManageConversations)
                .scaleEffect(motion.reduced ? 1 : (0.86 + 0.14 * revealProgress))
                .opacity(Double(revealProgress))
                .frame(width: max(Self.deleteActionWidth, currentReveal))
                .accessibilityLabel("Delete chat")
                .accessibilityValue(t.title)
                .accessibilityIdentifier("drawer-swipe-delete-" + t.id.uuidString)
                .accessibilityHidden(!isRevealed)
                .allowsHitTesting(isRevealed)
            }

            HStack(spacing: 0) {
                Button {
                    guard interactive else { return }
                    if suppressedTapID == t.id { return }
                    if revealedID != nil {
                        closeReveal()
                        return
                    }
                    studio.requestOpen(t.id) { close() }
                } label: {
                    HStack(spacing: Space.sm) {
                        VStack(alignment: .leading, spacing: Space.xs) {
                            Text(verbatim: t.title).font(.body.weight(.medium)).foregroundStyle(Ink.paper)
                                .lineLimit(type.isAccessibilitySize ? nil : 2).multilineTextAlignment(.leading)
                            ConversationSubtitle(thread: t, compact: true)
                            if studio.hasUnsentDraft(in: t.id) {
                                Label("Unsent draft", systemImage: "pencil")
                                    .font(.caption.weight(.semibold)).foregroundStyle(Ink.accent)
                            }
                            let unread = studio.unreadCount(in: t.id)
                            if unread > 0 {
                                Text(unread == 1 ? "1 new message" : "\(unread) new messages")
                                    .font(.caption2.weight(.semibold)).foregroundStyle(Ink.accent)
                                    .accessibilityIdentifier("unread-\(t.id.uuidString)")
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, Space.sm)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(minHeight: 44)
                }
                .accessibilityAddTraits(active ? .isSelected : [])
                .accessibilityIdentifier("drawer-thread-" + t.id.uuidString)
                .accessibilityAction(named: Text("Delete chat")) {
                    guard interactive, studio.canManageConversations else { return }
                    closeReveal()
                    deleteID = t.id
                }

                Button {
                    guard interactive else { return }
                    if suppressedTapID == t.id { return }
                    if revealedID == t.id {
                        closeReveal()
                        return
                    }
                    studio.togglePin(t.id)
                } label: {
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
            .padding(.leading, Space.md)
            .background {
                Ink.drawer
                if active { Ink.selectedSurface }
            }
            .overlay(alignment: .leading) {
                if active {
                    Capsule().fill(Ink.accent).frame(width: 3, height: Space.lg)
                        .padding(.leading, Space.xs).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Self.rowRadius, style: .continuous))
            .contentShape(Rectangle())
            .offset(x: -leadingSign * currentReveal)
            .simultaneousGesture(rowSwipeGesture(for: t.id, leadingSign: leadingSign))
        }
        .background {
            GeometryReader { proxy in
                Color.clear.preference(key: DrawerRowFramesKey.self, value: [t.id: proxy.frame(in: .named("workspace"))])
            }
        }
    }

    private func rowSwipeGesture(for id: UUID, leadingSign: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .named("workspace"))
            .updating($rowDragActive) { _, active, _ in active = true }
            .onChanged { value in
                guard interactive else { return }
                let dx = value.translation.width
                let dy = value.translation.height
                if draggingID != id {
                    guard abs(dx) > abs(dy) * 1.35 else { return }
                    if revealedID != nil && revealedID != id { closeReveal() }
                    let base: CGFloat = revealedID == id ? Self.deleteActionWidth : 0
                    let pull = -leadingSign * dx
                    guard base > 0 || pull > 0 else { return }
                    draggingID = id
                    suppressedTapID = id
                }
                guard draggingID == id else { return }
                let base: CGFloat = revealedID == id ? Self.deleteActionWidth : 0
                dragOffset = rubberBand(base + (-leadingSign * dx))
            }
            .onEnded { value in
                guard draggingID == id else { return }
                let base: CGFloat = revealedID == id ? Self.deleteActionWidth : 0
                let pull = base + (-leadingSign * value.translation.width)
                let predicted = base + (-leadingSign * value.predictedEndTranslation.width)
                let shouldReveal = pull > Self.deleteActionWidth * 0.45 || predicted > Self.deleteActionWidth * 0.72
                withAnimation(motion.feedback) {
                    draggingID = nil
                    dragOffset = 0
                    revealedID = shouldReveal ? id : nil
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                    if suppressedTapID == id { suppressedTapID = nil }
                }
            }
    }

    private func rubberBand(_ pull: CGFloat) -> CGFloat {
        let limit = Self.deleteActionWidth
        if pull <= 0 { return 0 }
        if pull <= limit { return pull }
        return limit + (pull - limit) * 0.25
    }

    private func closeReveal() {
        withAnimation(motion.feedback) {
            draggingID = nil
            dragOffset = 0
            revealedID = nil
        }
    }

    private func publishVisibleRowFrames() {
        guard interactive, !viewportFrame.isEmpty else {
            onVisibleRowFramesChange([])
            return
        }
        let validIDs = Set(matches.map(\.id))
        let visible = rowFrames.compactMap { id, rect -> CGRect? in
            guard validIDs.contains(id) else { return nil }
            let clipped = rect.intersection(viewportFrame)
            return clipped.isNull || clipped.isEmpty ? nil : clipped
        }
        onVisibleRowFramesChange(visible)
    }
}
