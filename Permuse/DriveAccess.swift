import Foundation
import UniformTypeIdentifiers

struct DriveRow: Identifiable, Hashable {
    let components: [String]
    let directory: Bool
    let size: Int?
    var id: [String] { components }
    var name: String { components.last ?? "" }
    var parentLabel: String { components.dropLast().joined(separator:" / ") }
}
struct DriveListing {
    var rows: [DriveRow]
    var capped: Bool
    var skipped: Int
}
enum DriveAccess {
    static let limit = 32_000_000
    static func makeGrant(_ url: URL, project: UUID?) throws -> DriveGrant {
        guard url.startAccessingSecurityScopedResource() else { throw LocalFailure("This provider did not grant folder access. Use Choose files instead.") }
        defer { url.stopAccessingSecurityScopedResource() }
        let attrs = try url.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
        guard attrs.isDirectory == true,attrs.isSymbolicLink != true else {throw LocalFailure("Choose a folder in Files.")}
        return DriveGrant(id:UUID(),label:url.lastPathComponent,bookmark:try url.bookmarkData(options:.minimalBookmark,includingResourceValuesForKeys:nil,relativeTo:nil),project:project)
    }
    static func using<T>(_ grant: DriveGrant, _ action: (URL) throws -> T) throws -> T {
        var stale=false
        let url:URL
        do {url=try URL(resolvingBookmarkData:grant.bookmark,options:[],relativeTo:nil,bookmarkDataIsStale:&stale)} catch {throw LocalFailure("The folder is no longer available. Reconnect it from Files.")}
        guard !stale,url.startAccessingSecurityScopedResource() else {throw LocalFailure("Access to this folder expired. Reconnect it, or choose individual files.")}
        defer {url.stopAccessingSecurityScopedResource()};return try action(url)
    }
    static func descendant(root:URL, parts:[String]) throws -> URL {
        guard root.isFileURL,parts.count <= 64 else { throw LocalFailure("Invalid folder path.") }
        let base=root.standardizedFileURL.resolvingSymlinksInPath();var dest=base
        for part in parts {
            guard !part.isEmpty,part != ".",part != "..",!part.contains("/"),!part.contains("\0") else {throw LocalFailure("Invalid folder path.")}
            dest.appendPathComponent(part)
            let values=try dest.resourceValues(forKeys:[.isSymbolicLinkKey]);guard values.isSymbolicLink != true else {throw LocalFailure("Links outside the folder are not followed.")}
        }
        let checked=dest.standardizedFileURL.resolvingSymlinksInPath()
        guard checked.path==base.path || checked.path.hasPrefix(base.path.hasSuffix("/") ? base.path : base.path+"/") else {throw LocalFailure("This file is outside the connected folder.")};return checked
    }
    private static func coordinated<T>(_ url:URL,_ work:(URL)throws->T)throws->T {
        var err:NSError?, result:Result<T,Error>?
        NSFileCoordinator().coordinate(readingItemAt:url,options:.withoutChanges,error:&err){resolved in result=Result{try work(resolved)}}
        if let result {return try result.get()};if let err {throw err};throw LocalFailure("The file provider could not open this item.")
    }
    /// Bounded, metadata-only search. Indexing never reads or sends file contents.
    static func list(root:URL,at parts:[String],matching raw:String) throws -> DriveListing {
        let query=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        let keys:Set<URLResourceKey>=[.isDirectoryKey,.isRegularFileKey,.isSymbolicLinkKey,.isPackageKey,.fileSizeKey]
        var queue=[parts], cursor=0, visited=0, skipped=0, rows:[DriveRow]=[]
        var capped=false
        scan: while cursor<queue.count {
            try Task.checkCancellation()
            let prefix=queue[cursor];cursor+=1
            do {
                let dir=try descendant(root:root,parts:prefix)
                let children=try coordinated(dir){try FileManager.default.contentsOfDirectory(at:$0,includingPropertiesForKeys:Array(keys),options:.skipsHiddenFiles)}
                for child in children {
                    try Task.checkCancellation(); visited+=1
                    if visited>3000 || rows.count==200 {capped=true;break scan}
                    guard let info=try? child.resourceValues(forKeys:keys) else {skipped+=1;continue}
                    guard info.isSymbolicLink != true,info.isPackage != true,info.isDirectory == true || info.isRegularFile == true else {continue}
                    let childParts=prefix+[child.lastPathComponent];let isDir=info.isDirectory == true
                    if query.isEmpty || child.lastPathComponent.localizedCaseInsensitiveContains(query) {rows.append(DriveRow(components:childParts,directory:isDir,size:info.fileSize))}
                    if !query.isEmpty,isDir,prefix.count-parts.count<8 {queue.append(childParts)}
                }
            } catch is CancellationError {throw CancellationError()} catch {if cursor==1 {throw error};skipped+=1}
        }
        rows.sort{a,b in if a.directory != b.directory {return a.directory};return a.name.localizedStandardCompare(b.name) == .orderedAscending};return DriveListing(rows:rows,capped:capped,skipped:skipped)
    }
    static func read(_ grant:DriveGrant,row:DriveRow,folder:URL,project:UUID?)throws->SourceFile {
        guard !row.directory,(row.size ?? 0)<=limit else {throw LocalFailure("Select a single file no larger than 32 MB.")}
        return try using(grant){root in let url=try descendant(root:root,parts:row.components);return try coordinated(url){resolved in try Task.checkCancellation();return try SourceImport.read(resolved,project:project,folder:folder)}}
    }
    static func readPicked(_ url:URL,folder:URL,project:UUID?)throws->SourceFile {
        let scope=url.startAccessingSecurityScopedResource();defer{if scope{url.stopAccessingSecurityScopedResource()}}
        return try coordinated(url){resolved in try Task.checkCancellation();return try SourceImport.read(resolved,project:project,folder:folder)}
    }
}
