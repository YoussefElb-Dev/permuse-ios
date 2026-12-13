import SwiftUI

/// No web view, remote images or embedded content. Stream raw text; format only once a turn ends.
struct AnswerView: View {
    let text: String
    var entry: Entry?
    @EnvironmentObject var studio: Studio
    @State private var citation: SourceFile?
    @State private var citationPage=0
    @AppMotion private var motion
    struct Block { var code: Bool; var language: String; var lines: [String] }
    private var blocks: [Block] {
        var out = [Block](), part = Block(code:false,language:"",lines:[])
        for line in text.components(separatedBy:"\n") {
            if line.hasPrefix("```") {
                if !part.lines.isEmpty { out.append(part) }; part = Block(code:!part.code,language:part.code ? "" : String(line.dropFirst(3)),lines:[])
            } else { part.lines.append(line) }
        }
        if !part.lines.isEmpty { out.append(part) }; return out
    }
    private func inline(_ lines: [String]) -> AttributedString {
        let text = lines.joined(separator:"\n").trimmingCharacters(in:.newlines)
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax:.inlineOnlyPreservingWhitespace)
        guard var rich = try? AttributedString(markdown:text,options:options) else { return AttributedString(text) }
        // Plain, selectable URLs; never turn untrusted model output into an automatic action.
        let linked = rich.runs.compactMap { $0.link == nil ? nil : $0.range }; for range in linked { rich[range].link = nil }; return rich
    }
    private struct Hit {let label:String;let file:SourceFile;let page:Int}
    private var citations:[Hit] {
        var found=Set<String>()
        return text.matches(of:#/\[([A-Fa-f0-9]{8}) p\.(\d+)\]/#).compactMap {match in
            guard let page=Int(match.2),let file=studio.bench.files.first(where:{$0.tag.lowercased()==String(match.1).lowercased()}),page>0,page<=file.pages.count,found.insert(String(match.0)).inserted else{return nil}
            return Hit(label:String(match.0)+" · "+file.name,file:file,page:page-1)
        }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:12) { ForEach(Array(blocks.enumerated()),id:\.offset) { _, block in
            if block.code { VStack(alignment:.leading,spacing:0) {
                HStack { Kicker(block.language.isEmpty ? "Code" : block.language); Spacer(); if let entry { Button { studio.bookmark(entry,text:block.lines.joined(separator:"\n")) } label: { Image(systemName:"bookmark").frame(minWidth:44,minHeight:44) }.accessibilityLabel("Bookmark code") }; CopyControl(text:block.lines.joined(separator:"\n"),label:"Copy code") }.padding(.horizontal,12)
                Divider(); ScrollView(.horizontal) { Text(verbatim:block.lines.joined(separator:"\n")).font(.system(.callout,design:.monospaced)).textSelection(.enabled).padding(12) }
            }.background(Ink.surface, in: RoundedRectangle(cornerRadius: 14)) } else { Text(inline(block.lines)).font(.system(.body, design: .serif)).lineSpacing(5).textSelection(.enabled).fixedSize(horizontal:false,vertical:true) }
        }
            ForEach(citations,id:\.label) { hit in
                Button(hit.label) {citationPage=hit.page;citation=hit.file}.font(.caption).buttonStyle(.bordered)
            }
        }.sheet(item:$citation) {file in NavigationStack {SourceReader(source:file,close:{citation=nil},initialPage:citationPage,openOriginal:true).environmentObject(studio).toolbar{Button("Done"){citation=nil}}}}
        .frame(maxWidth:.infinity,alignment:.leading).animation(motion.selection,value:blocks.count)
    }
}
