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
    var body: some View {
        Group {
            if studio.locked { VStack(alignment:.leading,spacing:18) {
                Seal(); Intro(index:"Local library",title:"Library unavailable",detail:"Unlock your iPhone and try again. Permuse will not replace a file it cannot read.")
                Button { studio.reload() } label: { ActionLabel(title:"Try again",icon:"arrow.clockwise",filled:true) }.buttonStyle(Press())
            }.padding(24).canvas() }
            else { Workspace() }

        }
        .task { studio.refreshStale() }
        .alert("Permuse",isPresented:Binding(get:{ studio.notice != nil },set:{ if !$0 { studio.notice = nil } })) { Button("OK") { studio.notice = nil } } message: { Text(studio.notice ?? "") }
    }
}
private struct Workspace: View {
    @EnvironmentObject var studio: Studio
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var type
    @State private var sidebar = false

    var body: some View {
        GeometryReader { geometry in
            let width = min(360, geometry.size.width * 0.80)
            ZStack(alignment: .leading) {
                VStack(spacing: 0) {
                    switch studio.tab {
                    case .chat: ChatView { setDrawer(true) }
                    case .library: NavigationStack { HistoryView() }
                    case .providers: ProvidersView()
                    }
                    if studio.tab != .chat { dock.fixedSize(horizontal: false, vertical: true) }
                }
                .background(Ink.canvas)
                .accessibilityHidden(sidebar)
                .allowsHitTesting(!sidebar)
                if sidebar {
                    Color.black.opacity(0.42).ignoresSafeArea().onTapGesture { setDrawer(false) }.accessibilityHidden(true)
                    WorkspaceDrawer(close: { setDrawer(false) }, navigate: go)
                        .frame(width: width)
                        .background { Ink.surface.ignoresSafeArea(.container, edges: .vertical) }
                        .transition(.move(edge: .leading))
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }.background { Ink.canvas.ignoresSafeArea() }
        .sensoryFeedback(.selection, trigger: studio.tab)
    }
    private func setDrawer(_ value: Bool) {
        withAnimation(reduced ? nil : .easeOut(duration: 0.22)) { sidebar = value }
    }
    private func go(_ tab: Studio.Tab) { studio.tab = tab; setDrawer(false) }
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
            VStack(spacing: 3) {
                Image(systemName: icon).font(.body)
                if !type.isAccessibilitySize { Text(name).font(.caption2.weight(.medium)) }
            }.frame(maxWidth: .infinity).frame(minHeight: 44)
                .foregroundStyle(selected ? Ink.paper : Ink.muted)
                .background(selected ? Ink.raised : .clear, in: Capsule())
        }.buttonStyle(Press()).accessibilityLabel(name).accessibilityIdentifier("tab-" + name)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
