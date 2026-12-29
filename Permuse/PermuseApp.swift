import SwiftUI

@main struct PermuseApp: App {
    @StateObject private var studio: Studio
    @StateObject private var shortcuts = ShortcutInbox()
    @Environment(\.scenePhase) var phase
    @MainActor init() {
        #if DEBUG
        if CommandLine.arguments.contains("-PermuseUITest") { _studio = StateObject(wrappedValue: TestRig.make()); return }
        #endif
        _studio = StateObject(wrappedValue: Studio())
    }
    var body: some Scene {
        WindowGroup {
            PrivacyGate().modifier(LiveStatusObserver())
                .environmentObject(studio).environmentObject(shortcuts)
                .preferredColorScheme(WorkspaceAppearance.shared.theme.scheme).tint(Ink.accent)
                .onOpenURL { url in
                    if let action = WidgetRoute(url: url) { shortcuts.pending = action }
                }
                #if DEBUG
                .modifier(FolioTestTraits())
                #endif
                .onChange(of: phase) { _, newPhase in
                    if newPhase == .active { studio.checkInbox(); if studio.locked || studio.recoveryNeeded { studio.reload() } else { studio.refreshStale() } }
                    if newPhase == .background { studio.checkpoint(); studio.relockProjects() }
                }
        }
        .commands { PermuseCommands() }
    }
}

struct RootView: View {
    @EnvironmentObject var studio: Studio
    @AppMotion private var motion
    @State private var showingFreshStartConfirmation = false
    var body: some View {
        ZStack {
            if studio.recoveryNeeded { recoveryView.transition(motion.screen) }
            else if studio.locked { lockedView.transition(motion.screen) }
            else { Workspace().modifier(BackupAutomationTrigger()).modifier(OutboxObserver()).transition(motion.screen) }
        }
        .animation(studio.locked ? nil : motion.selection, value: studio.locked)
        .sheet(item: $studio.assistantSheet, onDismiss: { studio.assistantInput = nil }) { item in
            AssistantToolSheet(item: item).environmentObject(studio).environmentObject(studio.skills)
        }
        .confirmationDialog("Keep this unsent draft?", isPresented: $studio.showDraftSwitchConfirmation, titleVisibility: .visible) {
            Button("Keep draft") { studio.resolveDraftSwitch(keepDraft: true) }
            Button("Discard draft", role: .destructive) { studio.resolveDraftSwitch(keepDraft: false) }
            Button("Stay here", role: .cancel) { studio.cancelDraftSwitch() }
        } message: {
            Text("You have text or attachments that have not been sent.")
        }
        .task {
            guard !studio.locked, !studio.recoveryNeeded else { return }
            studio.checkInbox(); studio.refreshStale(); studio.takeShortcut()
        }
        .onReceive(NotificationCenter.default.publisher(for: .init("ShortcutDraftReady"))) { _ in
            if !studio.locked && !studio.recoveryNeeded { studio.takeShortcut() }
        }
        .confirmationDialog("Start with a new library?", isPresented: $showingFreshStartConfirmation, titleVisibility: .visible) {
            Button("Preserve Copy and Start Fresh", role: .destructive) { studio.recoverCorruptLibrary() }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Permuse will first preserve the unreadable library in a protected copy on this iPhone. The original will only be replaced after that copy is verified.")
        }
        .alert("Permuse", isPresented: Binding(get: { studio.notice != nil }, set: { if !$0 { studio.notice = nil } })) {
            Button("OK") { studio.notice = nil }
        } message: { Text(studio.notice ?? "") }
    }
    private var lockedView: some View {
        VStack(alignment: .leading, spacing: 18) {
            Seal()
            Intro(index: "Local library", title: "Library unavailable", detail: "Unlock your iPhone and try again. Permuse will not replace a file it cannot read.")
            Button { studio.reload() } label: { ActionLabel(title: "Try again", icon: "arrow.clockwise", filled: true) }.buttonStyle(Press())
        }.padding(24).canvas()
    }

    private var recoveryView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Seal()
                Intro(index: "Local library", title: "Library needs recovery", detail: "Permuse cannot read the saved library in its current format. The original stays untouched unless you choose to start fresh.")
                NoteBox(icon: "externaldrive", text: "Protected recovery copies stay on this iPhone and are excluded from device backups.")
                Button { studio.reload() } label: { ActionLabel(title: "Try again", icon: "arrow.clockwise", filled: true) }.buttonStyle(Press())
                Button { showingFreshStartConfirmation = true } label: { ActionLabel(title: "Start fresh", icon: "arrow.counterclockwise") }.buttonStyle(Press())
            }.padding(24).frame(maxWidth: 520, alignment: .leading)
        }.canvas()
    }
}

/// Keep one hosting controller per destination. UIKit owns the Liquid Glass bar;
/// SwiftUI navigation stacks inside a tab never borrow another tab's navigation item.
@available(iOS 26, *)
private struct NativeSections: UIViewControllerRepresentable {
    @Binding var selection: Studio.Tab
    let content: (Studio.Tab) -> AnyView
    let chatObscured: Bool
    let hideBar: Bool
    let tabs: [Studio.Tab]
    let theme: WorkspaceTheme
    let accent: Color
    @EnvironmentObject private var studio: Studio
    @Environment(\.layoutDirection) private var direction
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var type

    final class Coordinator: NSObject, UITabBarControllerDelegate {
        var parent: NativeSections
        init(_ parent: NativeSections) { self.parent = parent }
        func tabBarController(_ controller: UITabBarController, didSelect viewController: UIViewController) {
            guard let i = controller.viewControllers?.firstIndex(of: viewController) else { return }
            guard parent.tabs.indices.contains(i) else { return }
            parent.selection = parent.tabs[i]
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    private func root(_ tab: Studio.Tab) -> AnyView {
        AnyView(content(tab).environment(\.layoutDirection, direction).environment(\.scenePhase, phase)
            .environment(\.dynamicTypeSize, type).preferredColorScheme(theme.scheme).tint(accent)
            .focusedSceneObject(studio))
    }
    func makeUIViewController(context: Context) -> UITabBarController {
        let controller = UITabBarController()
        controller.delegate = context.coordinator
        controller.view.backgroundColor = UIColor(Ink.canvas)
        controller.tabBar.tintColor = UIColor(accent)
        installTabs(controller, previous: [])
        return controller
    }
    private func installTabs(_ controller: UITabBarController, previous: [Studio.Tab]) {
        let existing = Dictionary(uniqueKeysWithValues: zip(previous, controller.viewControllers ?? []))
        controller.viewControllers = tabs.map { tab -> UIViewController in
            if let host = existing[tab] { return host }
            let host = UIHostingController(rootView: root(tab))
            host.view.backgroundColor = UIColor(Ink.canvas)
            host.tabBarItem = UITabBarItem(title: tab.title, image: UIImage(systemName: tab.glyph), tag: 0)
            host.tabBarItem.accessibilityIdentifier = "tab-" + tab.title
            return host
        }
    }
    func updateUIViewController(_ controller: UITabBarController, context: Context) {
        let previous = context.coordinator.parent
        context.coordinator.parent = self
        if previous.tabs != tabs { installTabs(controller, previous: previous.tabs) }
        controller.view.backgroundColor = UIColor(Ink.canvas)
        controller.tabBar.tintColor = UIColor(accent)
        controller.overrideUserInterfaceStyle = theme.scheme == .dark ? .dark : .light
        if controller.isTabBarHidden != hideBar {
            controller.setTabBarHidden(hideBar, animated: false)
        }
        if let index = tabs.firstIndex(of: selection), controller.selectedIndex != index {
            controller.selectedIndex = index
        }
        for (index, tab) in tabs.enumerated() {
            guard let host = controller.viewControllers?[index] as? UIHostingController<AnyView> else { continue }
            host.view.backgroundColor = UIColor(Ink.canvas)
            if previous.theme != theme || previous.accent != accent || previous.phase != phase || previous.direction != direction || previous.type != type ||
                (tab == .chat && previous.chatObscured != chatObscured) {
                host.rootView = root(tab)
            }
        }
    }
}

private struct Workspace: View {
    private enum DrawerPhase: Equatable {
        case closed, open, dragging(fromOpen: Bool), settling(toOpen: Bool)
    }
    @EnvironmentObject var studio: Studio
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.layoutDirection) private var direction
    @AppMotion private var motion
    @Namespace private var dockSelection
    @StateObject private var imageSession = ImageStudioSession()
    @State private var keyboardVisible = false
    @State private var drawer: DrawerPhase = .closed
    @State private var drawerProgress: CGFloat = 0
    @State private var drawerRowFrames: [CGRect] = []
    @GestureState private var touching = false

    private var tabs: [Studio.Tab] { WorkspaceAppearance.shared.layout.visible(selecting: studio.tab) }

    private var nativeTabBar: Bool {
        if #available(iOS 26, *) { return !type.isAccessibilitySize }
        return false
    }

    var body: some View {
        GeometryReader { geometry in
            let width = min(type.isAccessibilitySize ? 424 : 340, geometry.size.width * (type.isAccessibilitySize ? 0.88 : 0.78))
            let leadingSign: CGFloat = direction == .rightToLeft ? -1 : 1
            let contentShift = motion.reduced ? 0 : leadingSign * width * drawerProgress
            let cardRadius: CGFloat = motion.reduced ? 0 : 28 * drawerProgress
            let card = RoundedRectangle(cornerRadius: cardRadius, style: .continuous)

            let workspace = ZStack(alignment: direction == .rightToLeft ? .trailing : .leading) {
                sections
                .clipShape(card)
                // The native controller places its own bar relative to the window. Give it
                // the bottom edge *outside* the clip, without moving drawer or keyboard targets.
                .ignoresSafeArea(.container, edges: nativeTabBar ? .bottom : [])
                .offset(x: contentShift)
                .environment(\.layoutDirection, direction)
                .animation(motion.selection, value: studio.tab)
                .accessibilityElement(children: drawer == .closed ? .contain : .ignore)
                .accessibilityHidden(drawer != .closed)
                .allowsHitTesting(drawer == .closed)

                // Scrim + tap target over the exposed strip when the drawer is open.
                Color.black.opacity(0.32 * Double(drawerProgress))
                    .ignoresSafeArea()
                    .offset(x: contentShift)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                if drawer == .open {
                    HStack(spacing: 0) {
                        Spacer().frame(width: width)
                        Color.clear.contentShape(Rectangle()).onTapGesture { setDrawer(false) }
                    }
                    .environment(\.layoutDirection, direction)
                    .accessibilityHidden(true)
                    .transition(.identity)
                }

                // Drawer on top so Reduced Motion fade-in also covers the main surface cleanly.
                ZStack(alignment: .topLeading) {
                    if drawer != .closed {
                        WorkspaceDrawer(interactive: drawer == .open, close: { setDrawer(false) }, navigate: { tab in
                            guard drawer == .open else { return }
                            go(tab)
                        }, onVisibleRowFramesChange: { frames in
                            if drawerRowFrames != frames { drawerRowFrames = frames }
                        })
                            .environment(\.layoutDirection, direction)
                            .frame(width: width).frame(maxHeight: .infinity)
                            .background { Ink.drawer.ignoresSafeArea(.container, edges: .vertical) }
                            .accessibilityElement(children: .contain)
                            .accessibilityAddTraits(.isModal)
                            .accessibilityHidden(drawer != .open)
                            .transition(.identity)
                    }
                }
                .offset(x: motion.panelX(drawerProgress, width: width, sign: leadingSign))
                .opacity(motion.panelAlpha(drawerProgress))
                .allowsHitTesting(drawer == .open)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .environment(\.layoutDirection, .leftToRight)
            .coordinateSpace(name: "workspace")

            Group {
                if #available(iOS 18, *) {
                    workspace.gesture(DrawerPan(accepts: { x, y, start in
                        acceptsDrag(x: leadingSign * x, y: y, start: leadingSign > 0 ? start.x : geometry.size.width - start.x, startPoint: start)
                    }, changed: { delta in
                        dragChanged(leadingSign * delta, width: width)
                    }, ended: { delta, predicted in
                        dragEnded(leadingSign * delta, predicted: leadingSign * predicted, width: width)
                    }, cancelled: cancelDrag))
                } else {
                    workspace.simultaneousGesture(drawerGesture(width: width, extent: geometry.size.width))
                        .onChange(of: touching) { _, down in if !down { cancelDrag() } }
                }
            }
            .background {
                // Only the backing travels through the status and home-indicator areas.
                // Keep the foreground's UIKit hit and accessibility geometry unmasked.
                ZStack {
                    Ink.drawer
                    card.fill(Ink.canvas)
                        .overlay { card.strokeBorder(Color.white.opacity(0.14 * Double(drawerProgress)), lineWidth: 1) }
                        .shadow(color: .black.opacity(0.45 * Double(drawerProgress)), radius: 22, x: -leadingSign * 6, y: 0)
                        .offset(x: contentShift)
                }
                .ignoresSafeArea(.container)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .modifier(WorkspaceSurfaces(closeDrawer: { setDrawer(false) }))
        .modifier(ImageStudioLifetime(session: imageSession))
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardVisible = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardVisible = false }
        .sensoryFeedback(.selection, trigger: studio.tab)
        .focusedSceneObject(studio)
    }

    private func setDrawer(_ value: Bool) {
        let end: DrawerPhase = value ? .open : .closed
        guard drawer != end, drawer != .settling(toOpen: value) else { return }
        if !value { drawerRowFrames = [] }
        drawer = .settling(toOpen: value)
        withAnimation(motion.settle, completionCriteria: .logicallyComplete) {
            drawerProgress = value ? 1 : 0
        } completion: {
            if drawer == .settling(toOpen: value) { drawer = end }
        }
    }

    private func drawerGesture(width: CGFloat, extent: CGFloat) -> some Gesture {
        let sign: CGFloat = direction == .rightToLeft ? -1 : 1
        return DragGesture(minimumDistance: 10, coordinateSpace: .named("workspace"))
            .updating($touching) { _, down, _ in down = true }
            .onChanged { value in
                let delta = value.translation.width * sign
                if drawer == .open || drawer == .closed {
                    let start = sign > 0 ? value.startLocation.x : extent - value.startLocation.x
                    guard acceptsDrag(x: delta, y: value.translation.height, start: start, startPoint: value.startLocation) else { return }
                }
                dragChanged(delta, width: width)
            }
            .onEnded { value in
                dragEnded(sign * value.translation.width, predicted: sign * value.predictedEndTranslation.width, width: width)
            }
    }

    private func acceptsDrag(x: CGFloat, y: CGFloat, start: CGFloat, startPoint: CGPoint) -> Bool {
        guard drawer == .open || (drawer == .closed && studio.tab == .chat) else { return false }
        if drawer == .open && x != 0 && drawerRowFrames.contains(where: { $0.contains(startPoint) }) {
            return false
        }
        return DrawerTravel.accepts(x: x, y: y, start: start, open: drawer == .open)
    }

    private func dragChanged(_ delta: CGFloat, width: CGFloat) {
        if drawer == .closed || drawer == .open { drawer = .dragging(fromOpen: drawer == .open) }
        guard case .dragging(let origin) = drawer else { return }
        drawerProgress = DrawerTravel.fraction(open: origin, delta: delta, width: width)
    }

    private func dragEnded(_ delta: CGFloat, predicted: CGFloat, width: CGFloat) {
        guard case .dragging(let origin) = drawer else { return }
        setDrawer(DrawerTravel.destination(open: origin, delta: delta, predicted: predicted, width: width))
    }

    private func cancelDrag() {
        if case .dragging(let origin) = drawer { setDrawer(origin) }
    }

    @ViewBuilder private var sections: some View {
        if #available(iOS 26, *), nativeTabBar {
            NativeSections(selection: $studio.tab, content: { tab in
                AnyView(page(for: tab).environmentObject(studio))
            }, chatObscured: drawer != .closed, hideBar: keyboardVisible && studio.tab == .chat, tabs: tabs,
               theme: WorkspaceAppearance.shared.theme, accent: Ink.accent)
        } else if type.isAccessibilitySize {
            // Keep the large section switcher outside the scrolling region so
            // magnified labels never disappear under it.
            VStack(spacing: 0) {
                page(for: studio.tab).id(studio.tab).transition(motion.screen)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
                if !keyboardVisible { dock }
            }.background(Ink.canvas)
        } else {
            page(for: studio.tab).id(studio.tab).transition(motion.screen)
                .safeAreaInset(edge: .bottom, spacing: 0) { if !keyboardVisible { dock } }
        }
    }

    @ViewBuilder private func page(for tab: Studio.Tab) -> some View {
        if tab == .chat {
            LandscapeChatLibrary(drawerObscuresChat: drawer != .closed) { setDrawer(true) }
        } else {
            Group {
                switch tab {
                case .images: ImageStudioView(session: imageSession)
                case .explore: AssistantExploreView()
                case .library: NavigationStack { HistoryView() }
                case .providers: ProvidersView()
                case .chat: EmptyView()
                }
            }
            .modifier(DockClearance())
        }
    }

    private func go(_ tab: Studio.Tab) {
        studio.tab = tab
        setDrawer(false)
    }

    /// Material pill for earlier systems; a single section picker at accessibility sizes.
    @ViewBuilder private var dock: some View {
        Group {
            if type.isAccessibilitySize {
                Menu {
                    ForEach(tabs, id: \.self) { tab in
                        Button { go(tab) } label: {
                            Label(tab.title, systemImage: tab == studio.tab ? "checkmark" : tab.glyph)
                        }
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: studio.tab.glyph).foregroundStyle(Ink.accent)
                        Text(studio.tab.title).font(.headline).foregroundStyle(Ink.paper)
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down").foregroundStyle(Ink.muted)
                    }
                    .padding(.horizontal, 18).padding(.vertical, 6).frame(minHeight: 52)
                    .floatingCapsule(prominent: true)
                }
                .accessibilityLabel("Switch section")
                .accessibilityValue(studio.tab.title)
                .accessibilityIdentifier("section-switcher")
            } else {
                HStack(spacing: 2) {
                    ForEach(tabs, id: \.self) { tab in
                        destination(tab, tab.title, tab.glyph)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .floatingCapsule(prominent: true)
            }
        }
        .bottomPillWidth()
        .padding(.top, 4)
        .frame(maxWidth: .infinity)
        .background(Ink.canvas, ignoresSafeAreaEdges: .bottom)
    }

    private func destination(_ tab: Studio.Tab, _ name: String, _ icon: String) -> some View {
        let selected = studio.tab == tab
        return Button { go(tab) } label: {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: selected ? .semibold : .regular))
                    .symbolVariant(selected ? .fill : .none)
                Text(name)
                    .font(.system(size: 11, weight: selected ? .semibold : .medium))
                    .lineLimit(1).minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: 49)
            .foregroundStyle(selected ? Ink.paper : Ink.muted)
            .background {
                if selected {
                    if motion.reduced {
                        Capsule().fill(Ink.paper.opacity(0.12))
                    } else {
                        Capsule()
                            .fill(Ink.paper.opacity(0.12))
                            .overlay {
                                Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.7)
                            }
                            .matchedGeometryEffect(id: "selected-tab", in: dockSelection)
                    }
                }
            }
        }
        .buttonStyle(Press())
        .accessibilityLabel(name)
        .accessibilityIdentifier("tab-" + name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Use the host's measured safe area (UIKit's tab bar or the material
/// safeAreaInset). Do not add an estimated dock height a second time.
private struct DockClearance: ViewModifier {
    func body(content: Content) -> some View {
        GeometryReader { area in
            content
                .frame(width: area.size.width, height: max(0, area.size.height - Space.sm))
                .clipped()
                .overlay(alignment: .bottom) {
                    LinearGradient(colors: [Ink.canvas.opacity(0), Ink.canvas.opacity(0.88)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: Space.sm)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
        }
        .background(Ink.canvas, ignoresSafeAreaEdges: .bottom)
    }
}

struct ChatEditorFocus: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

private struct LandscapeChatLibrary: View {
    let drawerObscuresChat: Bool
    let showDrawer: () -> Void
    @Environment(\.dynamicTypeSize) private var type
    @State private var editing = false

    var body: some View {
        GeometryReader { geometry in
            let split = !editing && geometry.size.width > geometry.size.height &&
                geometry.size.width >= 740 && !type.isAccessibilitySize
            // Keep the editor at a stable structural position while rotating,
            // changing focus, and dismissing the keyboard.
            HStack(spacing: 0) {
                ChatView(drawerObscuresChat: drawerObscuresChat, showDrawer: showDrawer)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if split {
                    Rectangle().fill(Ink.line).frame(width: 1).padding(.vertical, Space.md)
                    NavigationStack { HistoryView(allowSearchShortcutFocus: false) }
                        .modifier(DockClearance())
                        .frame(width: min(420, max(320, geometry.size.width * 0.38)))
                        .frame(maxHeight: .infinity)
                }
            }
            .onPreferenceChange(ChatEditorFocus.self) { editing = $0 }
        }
    }
}

extension Studio.Tab {
    static let destinations: [Studio.Tab] = [.chat, .images, .explore, .library, .providers]
    var title: String {
        switch self {
        case .chat: return "Chat"
        case .images: return "Images"
        case .explore: return "Explore"
        case .library: return "Library"
        case .providers: return "Providers"
        }
    }
    var glyph: String {
        switch self {
        case .chat: return "bubble.left"
        case .images: return "photo.on.rectangle"
        case .explore: return "square.grid.2x2"
        case .library: return "books.vertical"
        case .providers: return "slider.horizontal.3"
        }
    }
}
