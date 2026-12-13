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
                if sidebar {
                    drawer.frame(width: width).transition(.move(edge: .leading))
                }
                VStack(spacing: 0) {
                    switch studio.tab {
                    case .chat: ChatView { setDrawer(true) }
                    case .library: NavigationStack { HistoryView() }
                    case .providers: ProvidersView()
                    }
                    if studio.tab != .chat { dock.fixedSize(horizontal: false, vertical: true) }
                }
                .background(Ink.canvas)
                .overlay { if sidebar { Color.black.opacity(0.16).contentShape(Rectangle()).onTapGesture { setDrawer(false) } } }
                .accessibilityHidden(sidebar)
                .offset(x: sidebar ? width : 0)
            }.frame(maxWidth: .infinity, alignment: .leading).background(Ink.surface).clipped()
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
    private var drawer: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack { Text("Permuse").font(.title2.weight(.semibold)); Spacer(); Button { setDrawer(false) } label: { Image(systemName: "xmark").frame(width: 44, height: 44).floating() }.accessibilityLabel("Close sidebar") }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Kicker("Workspace").padding(.vertical, 8)
                    drawerLink("Library", icon: "books.vertical") { go(.library) }
                        .accessibilityIdentifier("drawer-library")
                    drawerLink("Providers", icon: "slider.horizontal.3") { go(.providers) }
                    Kicker("Recent chats").padding(.top, 24).padding(.bottom, 8)
                    if studio.library.threads.isEmpty { Text("Your conversations will appear here.").font(.subheadline).foregroundStyle(Ink.muted).padding(.vertical, 8) }
                    ForEach(studio.library.threads.sorted { $0.updated > $1.updated }.prefix(12)) { t in
                        drawerLink(t.title, icon: "bubble.left") { studio.open(t.id); setDrawer(false) }
                    }
                }
            }
            Button { studio.newChat(); setDrawer(false) } label: { Label("New chat", systemImage: "square.and.pencil").font(.headline).foregroundStyle(Ink.canvas).padding(.horizontal, 20).frame(minHeight: 48).background(Ink.paper, in: Capsule()) }.frame(maxWidth: .infinity)
        }.padding(16).buttonStyle(Press()).foregroundStyle(Ink.paper).background(Ink.surface)
            .accessibilityAction(.escape) { setDrawer(false) }
    }
    private func drawerLink(_ name: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { HStack(spacing: 14) { Image(systemName: icon).frame(width: 22); Text(name).lineLimit(2); Spacer() }.padding(.vertical, 8).frame(minHeight: 48) }
    }
}
