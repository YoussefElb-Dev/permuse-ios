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

/// A system button keeps the row's pin target and VoiceOver activation point accurate
/// on iOS 18 while sitting beside a row with a context menu and swipe gesture.
private struct DrawerPinButton: UIViewRepresentable {
    let id: UUID
    let title: String
    let pinned: Bool
    let reduceMotion: Bool
    let action: () -> Void

    final class Coordinator: NSObject {
        var action: () -> Void
        var pinned: Bool?
        var dynamicTypeSize: DynamicTypeSize?
        init(_ action: @escaping () -> Void) { self.action = action }
        @objc func togglePin() { action() }
    }

    func makeCoordinator() -> Coordinator { Coordinator(action) }

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .system)
        button.addTarget(context.coordinator, action: #selector(Coordinator.togglePin), for: .touchUpInside)
        apply(to: button, context: context, animate: false)
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) {
        context.coordinator.action = action
        let animate = !reduceMotion && context.coordinator.pinned != nil && context.coordinator.pinned != pinned
        apply(to: button, context: context, animate: animate)
    }

    private func apply(to button: UIButton, context: Context, animate: Bool) {
        let typeSize = context.environment.dynamicTypeSize
        let needsImage = context.coordinator.pinned != pinned || context.coordinator.dynamicTypeSize != typeSize || button.image(for: .normal) == nil
        if needsImage {
            let symbol = UIImage.SymbolConfiguration(textStyle: .subheadline)
            let image = UIImage(systemName: pinned ? "pin.fill" : "pin", withConfiguration: symbol)
            if animate {
                UIView.transition(with: button, duration: 0.16, options: .transitionCrossDissolve) {
                    button.setImage(image, for: .normal)
                }
            } else {
                button.setImage(image, for: .normal)
            }
            context.coordinator.pinned = pinned
            context.coordinator.dynamicTypeSize = typeSize
        }
        button.tintColor = UIColor(pinned ? Ink.accent : Ink.muted)
        button.accessibilityLabel = pinned ? "Unpin chat" : "Pin chat"
        button.accessibilityIdentifier = "drawer-pin-" + id.uuidString
        button.accessibilityValue = title
    }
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

private struct GlassActionCapsule: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    let tint: Color

    @ViewBuilder func body(content: Content) -> some View {
        let strength = WorkspaceAppearance.shared.glassStrength
        if opaque || contrast == .increased || strength == 0 {
            content
                .background(tint, in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(contrast == .increased ? Color.white.opacity(0.9) : Color.white.opacity(0.22), lineWidth: contrast == .increased ? 1.5 : 0.8)
                        .allowsHitTesting(false)
                }
        } else {
            #if compiler(>=6.2)
            if #available(iOS 26, *) {
                let glass = Glass.regular.tint(tint.opacity(1 - strength * 0.16)).interactive()
                content.glassEffect(glass, in: Capsule())
            } else {
                fallback(content)
            }
            #else
            fallback(content)
            #endif
        }
    }

    private func fallback(_ content: Content) -> some View {
        let strength = WorkspaceAppearance.shared.glassStrength
        return content
            .background {
                Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay {
                        Capsule().fill(
                            LinearGradient(
                                colors: [tint.opacity(0.94 - strength * 0.08), tint.opacity(0.80 - strength * 0.10)],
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
            .shadow(color: tint.opacity(0.28), radius: 6, y: 2)
    }
}

private enum DrawerFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case pinned = "Pinned"
    case unread = "Unread"
    case drafts = "Drafts"
    var id: Self { self }
}

private enum DrawerRevealSide { case trailing, leading }

struct WorkspaceDrawer: View {
    private static let actionRevealWidth: CGFloat = 88
    private static let rowRadius: CGFloat = 16

    @EnvironmentObject private var studio: Studio
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.layoutDirection) private var direction
    @State private var query = ""
    @State private var activeFilter: DrawerFilter = .all
    @FocusState private var searching: Bool
    @State private var deleteID: UUID?
    @State private var renameID: UUID?
    @State private var renameDraft = ""
    @State private var undoDeleted: (id: UUID, title: String)?
    @State private var undoToken = UUID()
    @State private var revealedID: UUID?
    @State private var revealedSide: DrawerRevealSide = .trailing
    @State private var draggingID: UUID?
    @State private var dragOffset: CGFloat = 0
    @State private var suppressedTapID: UUID?
    @State private var revealHapticTrigger = 0
    @State private var pinHapticTrigger = 0
    @State private var viewportFrame: CGRect = .zero
    @State private var rowFrames: [UUID: CGRect] = [:]
    @GestureState private var rowDragActive = false
    @AppMotion private var motion
    let interactive: Bool
    let close: () -> Void
    let navigate: (Studio.Tab) -> Void
    var onVisibleRowFramesChange: ([CGRect]) -> Void = { _ in }

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var filtering: Bool { !term.isEmpty || activeFilter != .all }
    private var matches: [ChatThread] {
        studio.visibleThreads.filter { t in
            let textMatch = term.isEmpty || t.title.localizedCaseInsensitiveContains(term) || ModelName.matches(t.route.model, query: term) || t.messages.contains { $0.text.localizedCaseInsensitiveContains(term) }
            guard textMatch else { return false }
            switch activeFilter {
            case .all: return true
            case .pinned: return t.pinned == true
            case .unread: return studio.unreadCount(in: t.id) > 0
            case .drafts: return studio.hasUnsentDraft(in: t.id)
            }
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

            if searching || filtering {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(DrawerFilter.allCases) { filter in
                            let selected = activeFilter == filter
                            Button {
                                withAnimation(motion.feedback) { activeFilter = filter }
                            } label: {
                                Text(filter.rawValue)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(selected ? Ink.canvas : Ink.paper)
                                    .padding(.horizontal, 12)
                                    .frame(minHeight: 32)
                                    .background(selected ? Ink.accent : Ink.controlSurface, in: Capsule())
                                    .frame(minHeight: 44)
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(Press())
                            .accessibilityAddTraits(selected ? .isSelected : [])
                            .accessibilityIdentifier("drawer-filter-" + filter.rawValue.lowercased())
                        }
                    }
                    .padding(.horizontal, 2)
                }
                .scrollIndicators(.hidden)
                .transition(motion.appear)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: Space.xs) {
                    let items = matches
                    if !filtering {
                        VStack(spacing: 0) {
                            nav("Images", "photo.on.rectangle", .images).accessibilityIdentifier("drawer-images")
                            nav("Explore", "square.grid.2x2", .explore).accessibilityIdentifier("drawer-explore")
                            nav("Library", "books.vertical", .library).accessibilityIdentifier("drawer-library")
                            nav("Providers", "slider.horizontal.3", .providers).accessibilityIdentifier("drawer-providers")
                        }
                        Divider().overlay(Ink.line).padding(.vertical, 8)
                    } else if !items.isEmpty {
                        Text(items.count == 1 ? "1 match" : "\(items.count) matches")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Ink.muted)
                            .padding(.leading, Space.md)
                            .padding(.top, 2)
                    }
                    if items.isEmpty {
                        VStack(alignment: .leading, spacing: Space.sm) {
                            Text(!filtering ? "Recents" : "No matching chats")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(Ink.paper)
                            Text(!filtering ? "Your conversations will appear here." : "Try another filter, title, model, or message.")
                                .font(.footnote).foregroundStyle(Ink.muted)
                        }.padding(Space.md)
                    } else {
                        conversationRows(items)
                    }
                }
                .padding(.horizontal, 2)
                .padding(.bottom, 12)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(key: DrawerViewportFrameKey.self, value: proxy.frame(in: .named("workspace")))
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .onPreferenceChange(DrawerViewportFrameKey.self) { frame in
                viewportFrame = frame
                publishVisibleRowFrames()
            }
            .onPreferenceChange(DrawerRowFramesKey.self) { frames in
                rowFrames = frames
                publishVisibleRowFrames()
            }

            if let undo = undoDeleted, studio.canManageConversations {
                HStack(spacing: 10) {
                    Image(systemName: "trash").font(.caption.weight(.semibold)).foregroundStyle(Ink.muted)
                    Text("Deleted " + undo.title)
                        .font(.caption.weight(.medium)).foregroundStyle(Ink.paper)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button("Undo") {
                        if studio.restoreShelved(undo.id) {
                            withAnimation(motion.feedback) { undoDeleted = nil }
                        }
                    }
                    .font(.caption.weight(.semibold)).foregroundStyle(Ink.accent)
                    .frame(minWidth: 44, minHeight: 36)
                    .accessibilityIdentifier("drawer-undo-delete")
                }
                .padding(.leading, 14)
                .padding(.trailing, 8)
                .frame(minHeight: 44)
                .floatingCapsule(prominent: true, interactive: true)
                .transition(motion.appear)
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
        .sensoryFeedback(.impact(weight: .light), trigger: revealHapticTrigger)
        .sensoryFeedback(.impact(flexibility: .soft), trigger: pinHapticTrigger)
        .task(id: undoToken) {
            guard undoDeleted != nil else { return }
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled {
                withAnimation(motion.feedback) { undoDeleted = nil }
            }
        }
        .onChange(of: interactive) { _, ready in
            if !ready {
                searching = false
                closeReveal()
                undoDeleted = nil
            }
            publishVisibleRowFrames()
        }
        .onChange(of: studio.privacyEpoch) { _, _ in undoDeleted = nil; renameID = nil }
        .onChange(of: studio.locked) { _, locked in if locked { undoDeleted = nil; renameID = nil } }
        .onChange(of: query) { _, _ in closeReveal() }
        .onChange(of: activeFilter) { _, _ in closeReveal() }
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
        .alert("Rename conversation", isPresented: Binding(get: { renameID != nil }, set: { if !$0 { renameID = nil } }), presenting: renameID) { id in
            TextField("Conversation name", text: $renameDraft)
            Button("Cancel", role: .cancel) {}
            Button("Save") { studio.rename(id, to: renameDraft) }
                .disabled(!(1...100).contains(renameDraft.trimmingCharacters(in: .whitespacesAndNewlines).count))
        } message: { _ in
            Text("Use a name of up to 100 characters.")
        }
        .confirmationDialog(
            "Delete this conversation?",
            isPresented: Binding(get: { deleteID != nil }, set: { if !$0 { deleteID = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete conversation", role: .destructive) {
                if let id = deleteID {
                    let title = studio.visibleThreads.first(where: { $0.id == id })?.title ?? "chat"
                    closeReveal()
                    if studio.moveToRecentlyDeleted(id) {
                        withAnimation(motion.feedback) {
                            undoDeleted = (id: id, title: title)
                            undoToken = UUID()
                        }
                    }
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
        let grouped = !filtering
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
            guard isRevealed else { return 0 }
            return revealedSide == .trailing ? Self.actionRevealWidth : -Self.actionRevealWidth
        }()

        let trailingProgress = min(max(currentReveal / Self.actionRevealWidth, 0), 1)
        let leadingProgress = min(max(-currentReveal / Self.actionRevealWidth, 0), 1)

        return ZStack {
            if currentReveal > 0.5 {
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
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
                        .modifier(GlassActionCapsule(tint: Color(uiColor: .systemRed)))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(!studio.canManageConversations)
                    .scaleEffect(motion.reduced ? 1 : (0.86 + 0.14 * trailingProgress))
                    .opacity(Double(trailingProgress))
                    .frame(width: max(Self.actionRevealWidth, currentReveal))
                    .accessibilityLabel("Delete chat")
                    .accessibilityValue(t.title)
                    .accessibilityIdentifier("drawer-swipe-delete-" + t.id.uuidString)
                    .accessibilityHidden(!(isRevealed && revealedSide == .trailing))
                    .allowsHitTesting(isRevealed && revealedSide == .trailing)
                }
            }

            if currentReveal < -0.5 {
                HStack(spacing: 0) {
                    Button {
                        guard interactive, studio.canManageConversations else { return }
                        closeReveal()
                        studio.togglePin(t.id)
                        pinHapticTrigger += 1
                    } label: {
                        VStack(spacing: 2) {
                            Image(systemName: t.pinned == true ? "pin.slash.fill" : "pin.fill")
                                .font(.system(size: 14, weight: .semibold))
                            Text(t.pinned == true ? "Unpin" : "Pin")
                                .font(.caption2.weight(.semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                        .foregroundStyle(Ink.canvas)
                        .padding(.horizontal, 14)
                        .frame(minWidth: 74, minHeight: 44)
                        .modifier(GlassActionCapsule(tint: Ink.accent))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(!studio.canManageConversations)
                    .scaleEffect(motion.reduced ? 1 : (0.86 + 0.14 * leadingProgress))
                    .opacity(Double(leadingProgress))
                    .frame(width: max(Self.actionRevealWidth, -currentReveal))
                    .accessibilityLabel(t.pinned == true ? "Unpin chat" : "Pin chat")
                    .accessibilityValue(t.title)
                    .accessibilityIdentifier("drawer-swipe-pin-" + t.id.uuidString)
                    .accessibilityHidden(!(isRevealed && revealedSide == .leading))
                    .allowsHitTesting(isRevealed && revealedSide == .leading)
                    Spacer(minLength: 0)
                }
            }

            HStack(spacing: 0) {
                Button {
                    guard interactive else { return }
                    if suppressedTapID == t.id { return }
                    if revealedID != nil {
                        closeReveal()
                        return
                    }
                    if !term.isEmpty, let matched = t.messages.first(where: { $0.text.localizedCaseInsensitiveContains(term) }) {
                        studio.pendingSearchJump = (threadID: t.id, entryID: matched.id)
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
                    .padding(.leading, Space.md)
                    .padding(.vertical, Space.sm)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityAddTraits(active ? .isSelected : [])
                .accessibilityIdentifier("drawer-thread-" + t.id.uuidString)
                .accessibilityAction(named: Text("Delete chat")) {
                    guard interactive, studio.canManageConversations else { return }
                    closeReveal()
                    deleteID = t.id
                }
                // A context menu on the whole row obscures the sibling pin's
                // accessibility hit target on iOS 18. Keep it on the chat button.
                .contextMenu {
                    if studio.canManageConversations {
                        Button { studio.togglePin(t.id); pinHapticTrigger += 1 } label: {
                            Label(t.pinned == true ? "Unpin" : "Pin", systemImage: t.pinned == true ? "pin.slash" : "pin")
                        }
                        Button { renameDraft = t.title; renameID = t.id } label: {
                            Label("Rename", systemImage: "pencil")
                        }
                        Button { studio.archiveConversation(t.id) } label: {
                            Label("Archive", systemImage: "archivebox")
                        }
                        Divider()
                        Button(role: .destructive) { deleteID = t.id } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
                .simultaneousGesture(rowSwipeGesture(for: t.id, leadingSign: leadingSign))

                DrawerPinButton(
                    id: t.id,
                    title: t.title,
                    pinned: t.pinned == true,
                    reduceMotion: motion.reduced
                ) {
                    guard interactive else { return }
                    if suppressedTapID == t.id { return }
                    if revealedID == t.id {
                        closeReveal()
                        return
                    }
                    studio.togglePin(t.id)
                    pinHapticTrigger += 1
                }
                .frame(width: 44, height: 44)
                .padding(.trailing, Space.md)
            }
            .background {
                let shape = RoundedRectangle(cornerRadius: Self.rowRadius, style: .continuous)
                shape.fill(Ink.drawer)
                if active { shape.fill(Ink.selectedSurface) }
            }
            .overlay(alignment: .leading) {
                if active {
                    Capsule().fill(Ink.accent).frame(width: 3, height: Space.lg)
                        .padding(.leading, Space.xs).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .offset(x: -leadingSign * currentReveal)
        }
        .background {
            GeometryReader { proxy in
                Color.clear.preference(key: DrawerRowFramesKey.self, value: [t.id: proxy.frame(in: .named("workspace"))])
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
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
                    draggingID = id
                    suppressedTapID = id
                }
                guard draggingID == id else { return }
                let base: CGFloat = revealedID == id ? (revealedSide == .trailing ? Self.actionRevealWidth : -Self.actionRevealWidth) : 0
                dragOffset = rubberBand(base + (-leadingSign * dx))
            }
            .onEnded { value in
                guard draggingID == id else { return }
                let base: CGFloat = revealedID == id ? (revealedSide == .trailing ? Self.actionRevealWidth : -Self.actionRevealWidth) : 0
                let raw = base + (-leadingSign * value.translation.width)
                let predicted = base + (-leadingSign * value.predictedEndTranslation.width)
                let revealTrailing = raw > Self.actionRevealWidth * 0.45 || predicted > Self.actionRevealWidth * 0.72
                let revealLeading = raw < -Self.actionRevealWidth * 0.45 || predicted < -Self.actionRevealWidth * 0.72
                let wasRevealed = revealedID == id
                withAnimation(motion.feedback) {
                    draggingID = nil
                    dragOffset = 0
                    if revealTrailing {
                        revealedID = id
                        revealedSide = .trailing
                    } else if revealLeading {
                        revealedID = id
                        revealedSide = .leading
                    } else {
                        revealedID = nil
                    }
                }
                if (revealTrailing || revealLeading) && !wasRevealed {
                    revealHapticTrigger += 1
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                    if suppressedTapID == id { suppressedTapID = nil }
                }
            }
    }

    private func rubberBand(_ pull: CGFloat) -> CGFloat {
        let limit = Self.actionRevealWidth
        if pull > limit { return limit + (pull - limit) * 0.25 }
        if pull < -limit { return -limit + (pull + limit) * 0.25 }
        return pull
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
