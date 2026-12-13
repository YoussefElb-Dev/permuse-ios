import Foundation

struct FilePassage: Identifiable, Equatable {
    struct Key: Hashable { let file: UUID; let page: Int; let offset: Int }
    let id: Key
    let filename: String
    let label: String
    let text: String
    var citation: String { "[\(label) p.\(id.page + 1)]" }
}
enum FilePassages {
    // Inputs are the readable files in the current workspace. This search only uses the local text index.
    static func search(_ files:[SourceFile], query:String, limit:Int = 60) -> [FilePassage] {
        let term=query.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !term.isEmpty,limit>0 else {return []}
        var matches:[FilePassage]=[]
        for file in files {for (page,body) in file.pages.enumerated() {
            if Task.isCancelled {return []}
            guard let hit=body.range(of:term,options:[.caseInsensitive,.diacriticInsensitive]) else {continue}
            let start=body.index(hit.lowerBound,offsetBy:-200,limitedBy:body.startIndex) ?? body.startIndex
            let end=body.index(hit.upperBound,offsetBy:450,limitedBy:body.endIndex) ?? body.endIndex
            let excerpt=(start==body.startIndex ? "" : "…") + String(body[start..<end]) + (end==body.endIndex ? "" : "…")
            matches.append(.init(id:.init(file:file.id,page:page,offset:body.distance(from:body.startIndex,to:hit.lowerBound)),filename:file.name,label:file.tag,text:excerpt))
            if matches.count>=limit {return matches}
        }}
        return matches
    }
}
