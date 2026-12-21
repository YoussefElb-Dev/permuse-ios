import SwiftUI
struct ProjectRoom: View {
    @EnvironmentObject var studio:Studio
    let desk:Desk;let close:()->Void
    @State private var message=""
    var body:some View {
        List {
            if studio.canAccess(desk.id) {
                Text(desk.instructions)
                Button("Start project chat") {studio.beginDesk(desk) { close() }}
                NavigationLink("Project files") {SourceShelf(project:desk.id,close:close)}
                ForEach(studio.visibleThreads.filter{$0.project==desk.id}) { t in Button(t.title){studio.requestOpen(t.id) { close() }} }
                Button(studio.projectPrivacy.protectedProjects.contains(desk.id) ? "Remove project lock" : "Protect with Face ID or passcode") {authenticate(protect:!studio.projectPrivacy.protectedProjects.contains(desk.id))}
            } else {Button("Unlock project") {authenticate(protect:nil)}}
            if !message.isEmpty {Text(message).font(.footnote)}
        }.folioForm().navigationTitle(studio.canAccess(desk.id) ? desk.name : "Locked project")
    }
    private func authenticate(protect:Bool?) {Task {do {try await studio.authenticateProject(desk.id,protect:protect)}catch{message=error.localizedDescription}}}
}
