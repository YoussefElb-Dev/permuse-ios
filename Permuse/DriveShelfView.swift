import SwiftUI
import UniformTypeIdentifiers

struct DriveShelfView: View {
    @EnvironmentObject private var studio:Studio
    let close:()->Void
    @State private var picker=false
    @State private var folderMode=false
    @State private var busy=false
    @State private var error:String?
    @State private var imported:SourceFile?
    @State private var showImport=false
    var body: some View {
        List {
            Section {
                Button { folderMode=false;picker=true } label:{Label("Choose Drive files",systemImage:"doc.badge.plus")}
                    .accessibilityIdentifier("choose-drive-files")
                Button { folderMode=true;picker=true } label:{Label("Connect a folder",systemImage:"folder.badge.plus")}
            } footer:{Text("In Files, tap Browse → Locations. For Google Drive or OneDrive, install and sign in to its app, then enable it in Files. Some providers only support choosing individual files.")}
            if busy {ProgressView("Opening from Files…")}
            if let error {Text(error).foregroundStyle(.secondary).accessibilityIdentifier("drive-error")}
            if !studio.visibleDrives.isEmpty {
                Section("Connected folders") {ForEach(studio.visibleDrives) {grant in
                    NavigationLink { DriveBrowser(grant:grant,close:close) } label:{Label(grant.label,systemImage:"folder")}
                    .swipeActions {Button("Disconnect",role:.destructive){disconnect(grant)}}
                }}
            }
            Section { NavigationLink("Ask your imported files") { AskFilesView(close:close) }; NavigationLink("Previously imported files") {SourceShelf(project:studio.thread?.project,close:close)} } footer:{Text("Connecting a folder saves read access to that folder. Opening a file imports a local copy for review. Disconnecting stops future browsing; remove any local copies in Previously imported files.")}
        }.folioForm().navigationTitle("Drive & Files").navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented:$picker,allowedContentTypes:folderMode ? [.folder] : [.item],allowsMultipleSelection:!folderMode) { result in
            do {
                let urls=try result.get(); guard !urls.isEmpty else {return};let project=studio.thread?.project
                if folderMode {try studio.changeDrive(DriveAccess.makeGrant(urls[0],project:project));error=nil}
                else {importURLs(urls,project:project)}
            } catch let e as CocoaError where e.code == .userCancelled { }
            catch {self.error=error.localizedDescription}
        }.disabled(busy)
        .navigationDestination(isPresented:$showImport) { if let imported {SourceReader(source:imported,close:close)} }
    }
    private func disconnect(_ grant:DriveGrant){do{try studio.changeDrive(grant,removing:true)}catch{self.error=error.localizedDescription}}
    private func importURLs(_ urls:[URL],project:UUID?){
        busy=true;error=nil;let folder=studio.disk.folder
        Task {
            defer{busy=false};var failures:[String]=[];var last:SourceFile?
            for url in urls {
                do {
                    let file=try await Task.detached(priority:.userInitiated){try DriveAccess.readPicked(url,folder:folder,project:project)}.value
                    try studio.commitImportedCopy(file);last=file
                } catch {failures.append(url.lastPathComponent+": "+error.localizedDescription)}
            }
            if !failures.isEmpty {self.error=failures.joined(separator:"\n")}
            else if urls.count==1,let last {imported=last;showImport=true}
            else {self.error="Imported \(urls.count) files. Open Previously imported files to choose what to include."}
        }
    }
}

struct DriveBrowser: View {
    @EnvironmentObject private var studio:Studio
    let grant:DriveGrant;let close:()->Void
    @State private var parts:[String]=[]
    @State private var query=""
    @State private var reload=0
    @State private var listing:DriveListing?
    @State private var error:String?
    @State private var importing=false
    @State private var source:SourceFile?
    @State private var review=false
    @State private var disconnected=false
    @Environment(\.dismiss) private var dismiss
    struct Search:Hashable {let parts:[String];let query:String;let reload:Int}
    var body:some View { List {
        if !parts.isEmpty {Button("Up one folder"){parts.removeLast();query=""}}
        if let error {Text(error).foregroundStyle(.secondary);Button("Refresh"){reload+=1}}
        if importing {ProgressView("Importing a local copy…")}
        if let listing {
            if listing.rows.isEmpty && error==nil {Text(query.isEmpty ? "This folder is empty." : "No matching names.").foregroundStyle(.secondary)}
            ForEach(listing.rows) { row in
                Button { select(row) } label: {
                    HStack { Image(systemName:row.directory ? "folder" : "doc"); VStack(alignment:.leading){Text(row.name); if !query.isEmpty { Text(row.parentLabel).font(.caption).foregroundStyle(.secondary) } } }
                }
            }
            if listing.capped {Text("Showing bounded results. Narrow the search or open a subfolder.").font(.caption)}
            if listing.skipped>0 {Text("Some items could not be read from this provider.").font(.caption)}
        } else if error==nil {ProgressView("Reading file names…")}
    }.folioForm().disabled(importing).navigationTitle(parts.last ?? grant.label).navigationBarTitleDisplayMode(.inline)
        .searchable(text:$query,prompt:"Find a file by name").toolbar {Button { disconnected=true } label: { Image(systemName:"link.badge.plus").accessibilityLabel("Disconnect folder") }}
        .confirmationDialog("Disconnect this folder?",isPresented:$disconnected){Button("Disconnect",role:.destructive){do{try studio.changeDrive(grant,removing:true);dismiss()}catch{self.error=error.localizedDescription}}}
        .task(id:Search(parts:parts,query:query,reload:reload)) {await search()}
        .navigationDestination(isPresented:$review){if let source{SourceReader(source:source,close:close)}}
    }
    private func search() async {
        guard studio.visibleDrives.contains(where:{$0.id==grant.id}) else {listing=nil;error="This folder is disconnected or locked.";return}
        let captured=parts, term=query
        listing=nil;error=nil
        do {
            if !term.isEmpty {try await Task.sleep(for:.milliseconds(300))}
            let task=Task.detached(priority:.userInitiated){try DriveAccess.using(grant){try DriveAccess.list(root:$0,at:captured,matching:term)}}
            let result=try await withTaskCancellationHandler {try await task.value} onCancel:{task.cancel()}
            try Task.checkCancellation();listing=result
        } catch {if !Task.isCancelled {self.error=error.localizedDescription}}
    }
    private func select(_ row:DriveRow){
        if row.directory {parts=row.components;query="";return}
        importing=true;error=nil;let folder=studio.disk.folder;let project=grant.project ?? studio.thread?.project
        Task {defer{importing=false};do {
            let copy=try await Task.detached(priority:.userInitiated){try DriveAccess.read(grant,row:row,folder:folder,project:project)}.value
            guard studio.visibleDrives.contains(where:{$0.id==grant.id}) else {studio.discardUncommittedCopy(copy);throw LocalFailure("The folder was disconnected or locked.")}
            try studio.commitImportedCopy(copy);source=copy;review=true
        }catch{self.error=error.localizedDescription}}
    }
}

extension Studio {
    func discardUncommittedCopy(_ file:SourceFile){try? FileManager.default.removeItem(at:SourceImport.location(file,folder:disk.folder).deletingLastPathComponent())}
    func commitImportedCopy(_ file:SourceFile)throws{do{try commitSource(file)}catch{discardUncommittedCopy(file);throw error}}
}
