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
            PrivacyGate().environmentObject(studio).preferredColorScheme(.dark).tint(Ink.accent)
                #if DEBUG
                .modifier(FolioTestTraits())
                #endif
                .onChange(of:phase) { _, newPhase in
                    if newPhase == .active { studio.checkInbox(); if studio.locked { studio.reload() } else { studio.refreshStale() } }
                    if newPhase == .background { studio.checkpoint(); studio.relockProjects() }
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
        .animation(studio.locked ? nil : motion.selection,value:studio.locked)
        .sheet(item:$studio.assistantSheet,onDismiss:{ studio.assistantInput = nil }) { item in
            AssistantToolSheet(item:item).environmentObject(studio).environmentObject(studio.skills)
        }
        .task { studio.checkInbox(); studio.refreshStale(); studio.takeShortcut() }
        .onReceive(NotificationCenter.default.publisher(for:.init("ShortcutDraftReady"))) { _ in studio.takeShortcut() }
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
    private enum DrawerPhase: Equatable {
        case closed, open, dragging(fromOpen: Bool), settling(toOpen: Bool)
    }
    @EnvironmentObject var studio: Studio
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.layoutDirection) private var direction
    @AppMotion private var motion
    @Namespace private var dockSelection
    @State private var drawer: DrawerPhase = .closed
    @State private var drawerProgress: CGFloat = 0
    @GestureState private var touching = false

    var body: some View {
        GeometryReader { geometry in
            let width = min(type.isAccessibilitySize ? 424 : 360, geometry.size.width * (type.isAccessibilitySize ? 0.88 : 0.80))
            let leadingSign: CGFloat = direction == .rightToLeft ? -1 : 1
            // Use physical coordinates for the moving panel and finger, restoring the
            // reading direction inside every content view. This prevents double mirroring.
            ZStack(alignment: direction == .rightToLeft ? .trailing : .leading) {
                VStack(spacing: 0) {
                    ZStack { page(for: studio.tab).id(studio.tab).transition(motion.screen) }
                        .frame(maxWidth:.infinity,maxHeight:.infinity)
                    if studio.tab != .chat { dock.fixedSize(horizontal: false, vertical: true).transition(motion.appear) }
                }
                .background(Ink.canvas)
                .environment(\.layoutDirection,direction)
                .animation(motion.selection, value: studio.tab)
                .accessibilityElement(children: drawer == .closed ? .contain : .ignore)
                .accessibilityHidden(drawer != .closed)
                .allowsHitTesting(drawer == .closed)

                // The scrim is paint only. Only the exposed strip may dismiss the drawer.
                Color.black.opacity(0.42 * Double(drawerProgress)).ignoresSafeArea()
                    .allowsHitTesting(false).accessibilityHidden(true)
                if drawer == .open {
                    HStack(spacing: 0) {
                        Spacer().frame(width: width)
                        Color.clear.contentShape(Rectangle()).onTapGesture { setDrawer(false) }
                    }.environment(\.layoutDirection,direction).accessibilityHidden(true).transition(.identity)
                }
                // The transform stays mounted for the slide, but its surface, controls
                // and hit shapes are all removed at rest on the closed side.
                ZStack(alignment: .topLeading) {
                    if drawer != .closed {
                        WorkspaceDrawer(interactive: drawer == .open, close: { setDrawer(false) }, navigate: go)
                            .environment(\.layoutDirection,direction)
                            .frame(width: width).frame(maxHeight: .infinity)
                            .background { Ink.surface.ignoresSafeArea(.container, edges: .vertical) }
                            .accessibilityElement(children: .contain)
                            .accessibilityAddTraits(.isModal)
                            .accessibilityHidden(drawer != .open)
                            .transition(.identity)
                    }
                }
                .offset(x: motion.panelX(drawerProgress, width: width, sign: leadingSign))
                .opacity(motion.panelAlpha(drawerProgress))
                .allowsHitTesting(drawer == .open)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .environment(\.layoutDirection,.leftToRight)
                .coordinateSpace(name: "workspace")
                .simultaneousGesture(drawerGesture(width: width, extent: geometry.size.width))
                .onChange(of: touching) { _, down in
                    // onEnded is not called when UIKit cancels a recognizer.
                    if !down, case .dragging(let origin) = drawer { setDrawer(origin) }
                }
        }.background { Ink.canvas.ignoresSafeArea() }
        .sensoryFeedback(.selection, trigger: studio.tab)
    }
    private func setDrawer(_ value: Bool) {
        let end: DrawerPhase = value ? .open : .closed
        guard drawer != end, drawer != .settling(toOpen: value) else { return }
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
                let fromOpen: Bool
                switch drawer {
                case .dragging(let origin): fromOpen = origin
                case .open, .closed:
                    fromOpen = drawer == .open
                    let start = sign > 0 ? value.startLocation.x : extent - value.startLocation.x
                    // Leave the system back gesture alone on pushed provider screens.
                    guard fromOpen || studio.tab == .chat,
                          DrawerTravel.accepts(x: delta, y: value.translation.height, start: start, open: fromOpen) else { return }
                    drawer = .dragging(fromOpen: fromOpen)
                case .settling: return
                }
                drawerProgress = DrawerTravel.fraction(open: fromOpen, delta: delta, width: width)
            }
            .onEnded { value in
                guard case .dragging(let fromOpen) = drawer else { return }
                setDrawer(DrawerTravel.destination(open: fromOpen, delta: sign * value.translation.width,
                                                   predicted: sign * value.predictedEndTranslation.width, width: width))
            }
    }
    @ViewBuilder private func page(for tab: Studio.Tab) -> some View {
        switch tab {
        case .chat: ChatView(drawerObscuresChat: drawer != .closed) { setDrawer(true) }
        case .images: ImageStudioView()
        case .explore: AssistantExploreView()
        case .library: NavigationStack { HistoryView() }
        case .providers: ProvidersView()
        }
    }
    private func go(_ tab: Studio.Tab) {
        studio.tab = tab
        setDrawer(false)
    }
    @ViewBuilder private var dock: some View {
        VStack(spacing:0) {
            Rectangle().fill(Ink.line).frame(height:1).accessibilityHidden(true)
            if type.isAccessibilitySize {
                Menu {
                    ForEach(Studio.Tab.destinations,id:\.self) { tab in
                        Button { go(tab) } label: { Label(tab.title,systemImage:tab == studio.tab ? "checkmark" : tab.glyph) }
                    }
                } label: {
                    HStack(spacing:12) {
                        Image(systemName:studio.tab.glyph).foregroundStyle(Ink.accent)
                        Text(studio.tab.title).font(.headline); Spacer(); Image(systemName:"chevron.up.chevron.down")
                    }.padding(.horizontal,20).padding(.vertical,4).frame(minHeight:48)
                }.accessibilityLabel("Switch section").accessibilityValue(studio.tab.title).accessibilityIdentifier("section-switcher")
            } else {
                HStack(spacing:2) {
                    ForEach(Studio.Tab.destinations,id:\.self) { tab in destination(tab,tab.title,tab.glyph) }
                }.padding(.horizontal,8).padding(.top,3).padding(.bottom,2).frame(maxWidth:620)
            }
        }.background { Ink.surface.ignoresSafeArea(.container,edges:.bottom) }
    }
    private func destination(_ tab: Studio.Tab, _ name: String, _ icon: String) -> some View {
        let selected = studio.tab == tab
        return Button { go(tab) } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.body.weight(selected ? .semibold : .regular)).symbolVariant(selected ? .fill : .none)
                Text(name).font(.caption2.weight(selected ? .semibold : .regular))
            }.frame(maxWidth: .infinity).frame(minHeight: 44)
                .foregroundStyle(selected ? Ink.accent : Ink.muted)
                .background {
                    if selected {
                        if motion.reduced { RoundedRectangle(cornerRadius:12,style:.continuous).fill(Ink.raised) }
                        else { RoundedRectangle(cornerRadius:12,style:.continuous).fill(Ink.raised).matchedGeometryEffect(id:"selected-tab",in:dockSelection) }
                    }
                }
        }.buttonStyle(Press()).accessibilityLabel(name).accessibilityIdentifier("tab-" + name)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

extension Studio.Tab {
    static let destinations: [Studio.Tab] = [.chat,.images,.explore,.library,.providers]
    var title: String {
        switch self { case .chat: return "Chat"; case .images: return "Images"; case .explore: return "Explore"; case .library: return "Library"; case .providers: return "Providers" }
    }
    var glyph: String {
        switch self { case .chat: return "bubble.left"; case .images: return "photo.on.rectangle"; case .explore: return "square.grid.2x2"; case .library: return "books.vertical"; case .providers: return "slider.horizontal.3" }
    }
}
