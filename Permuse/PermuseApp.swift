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
            else { TabView(selection:$studio.tab) {
                NavigationStack { ChatView() }.tabItem { Label("Chat",systemImage:"bubble.left") }.tag(Studio.Tab.chat)
                NavigationStack { HistoryView() }.tabItem { Label("Library",systemImage:"books.vertical") }.tag(Studio.Tab.library)
                ProvidersView().tabItem { Label("Providers",systemImage:"slider.horizontal.3") }.tag(Studio.Tab.providers)
            }.toolbarBackground(Ink.surface,for:.tabBar).sensoryFeedback(.selection,trigger:studio.tab) }
        }
        .task { studio.refreshStale() }
        .alert("Permuse",isPresented:Binding(get:{ studio.notice != nil },set:{ if !$0 { studio.notice = nil } })) { Button("OK") { studio.notice = nil } } message: { Text(studio.notice ?? "") }
    }
}
