import SwiftUI

@main struct PermuseApp: App {
    @StateObject private var studio: Studio
    @Environment(\.scenePhase) var phase
    @MainActor init() {
        #if DEBUG
        if CommandLine.arguments.contains("-PermuseUITest") { _studio = StateObject(wrappedValue:TestRig.make()); return }
        #endif
        _studio = StateObject(wrappedValue:Studio())
    }
    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(studio).preferredColorScheme(.dark).tint(Ink.accent)
                .onChange(of:phase) { _, newPhase in
                    if newPhase == .active { if studio.locked { studio.reload() } else { studio.refreshStale() } }
                    if newPhase == .background { studio.checkpoint() }
                }
        }
    }
}
struct RootView: View {
    @EnvironmentObject var studio: Studio
    @AppMotion private var motion
    var body: some View {
        ZStack {
            if studio.locked { lockedView.transition(motion.screen) }
            else { Workspace().transition(motion.screen) }
        }
        .animation(motion.selection,value:studio.locked)
        .task { studio.refreshStale() }
        .alert("Permuse",isPresented:Binding(get:{ studio.notice != nil },set:{ if !$0 { studio.notice = nil } })) { Button("OK") { studio.notice = nil } } message: { Text(studio.notice ?? "") }
    }
    private var lockedView: some View {
        VStack(alignment:.leading,spacing:18) {
            Seal(); Intro(index:"Local library",title:"Library unavailable",detail:"Unlock your iPhone and try again. Permuse will not replace a file it cannot read.")
            Button { studio.reload() } label: { ActionLabel(title:"Try again",icon:"arrow.clockwise",filled:true) }.buttonStyle(Press())
        }.padding(24).canvas()
    }
}
private struct Workspace: View {
    @EnvironmentObject var studio: Studio
    @Environment(\.dynamicTypeSize) private var type
    @AppMotion private var motion
    @Namespace private var dockSelection
    @State private var sidebar = false
    @State private var drawerProgress: CGFloat = 0
    @State private var drawerDragging = false
    @State private var drawerDragStartedOpen = false

    var body: some View {
        GeometryReader { geometry in
            let width = min(360, geometry.size.width * 0.80)
            let drawerActive = sidebar || drawerProgress > 0.001
            ZStack(alignment: .leading) {
                VStack(spacing: 0) {
                    ZStack { page(for: studio.tab).id(studio.tab).transition(motion.screen) }
                        .frame(maxWidth:.infinity,maxHeight:.infinity)
                        .animation(motion.selection,value:studio.tab)
                    if studio.tab != .chat { dock.fixedSize(horizontal: false, vertical: true) }
                }
                .background(Ink.canvas)
                .accessibilityHidden(drawerActive)
                .allowsHitTesting(!drawerActive)
                if drawerActive {
                    Color.black.opacity(0.42 * motion.panelAlpha(drawerProgress)).ignoresSafeArea().contentShape(Rectangle())
                        .onTapGesture { setDrawer(false) }.transition(.opacity).accessibilityHidden(true)
                    WorkspaceDrawer(close: { setDrawer(false) }, navigate: go)
                        .frame(width: width)
                        .background { Ink.surface.ignoresSafeArea(.container, edges: .vertical) }
                        .offset(x: motion.panelX(drawerProgress,width:width,sign:1))
                        .transition(motion.reduced ? .identity : .move(edge: .leading))
                        .zIndex(1)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .simultaneousGesture(drawerGesture(width:width))
        }.background { Ink.canvas.ignoresSafeArea() }
        .sensoryFeedback(.selection, trigger: studio.tab)
    }
    private func setDrawer(_ value: Bool) {
        let target: CGFloat = value ? 1 : 0
        guard sidebar != value || abs(drawerProgress - target) > 0.001 else { return }
        if motion.reduced { sidebar = value; drawerProgress = target; drawerDragging = false; return }
        withAnimation(motion.settle) { sidebar = value; drawerProgress = target; drawerDragging = false }
    }
    private func drawerGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance:10).onChanged { value in
            if !drawerDragging {
                guard DrawerTravel.accepts(x:value.translation.width,y:value.translation.height,start:value.startLocation.x,open:sidebar) else { return }
                drawerDragStartedOpen = sidebar; drawerDragging = true
                if !sidebar { sidebar = true; drawerProgress = 0 }
            }
            drawerProgress = DrawerTravel.fraction(open:drawerDragStartedOpen,delta:value.translation.width,width:width)
        }.onEnded { value in
            guard drawerDragging else { return }
            let opened = drawerDragStartedOpen; drawerDragging = false
            setDrawer(DrawerTravel.destination(open:opened,delta:value.translation.width,predicted:value.predictedEndTranslation.width,width:width))
        }
    }
    @ViewBuilder private func page(for tab: Studio.Tab) -> some View {
        switch tab {
        case .chat: ChatView { setDrawer(true) }
        case .library: NavigationStack { HistoryView() }
        case .providers: ProvidersView()
        }
    }
    private func go(_ tab: Studio.Tab) {
        withAnimation(motion.selection) { studio.tab = tab }
        setDrawer(false)
    }
    private var dock: some View {
        HStack(spacing: 2) {
            destination(.chat, "Chat", "bubble.left")
            destination(.library, "Library", "books.vertical")
            destination(.providers, "Providers", "slider.horizontal.3")
        }.padding(4).floating(30).frame(maxWidth: 620).padding(.horizontal, 14).padding(.vertical, 5)
    }
    private func destination(_ tab: Studio.Tab, _ name: String, _ icon: String) -> some View {
        let selected = studio.tab == tab
        return Button { go(tab) } label: {
            ZStack {
                if selected { Capsule().fill(Ink.raised).matchedGeometryEffect(id:"selected-tab",in:dockSelection) }
                VStack(spacing: 3) {
                    Image(systemName: icon).font(.body).contentTransition(motion.glyph)
                    if !type.isAccessibilitySize { Text(name).font(.caption2.weight(.medium)) }
                }.frame(maxWidth: .infinity).frame(minHeight: 44)
            }.foregroundStyle(selected ? Ink.paper : Ink.muted)
        }.buttonStyle(Press()).accessibilityLabel(name).accessibilityIdentifier("tab-" + name)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
