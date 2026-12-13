import SwiftUI

/// No web view, remote images or embedded content. Stream raw text; format only once a turn ends.
struct AnswerView: View {
    let text: String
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
    var body: some View {
        VStack(alignment:.leading,spacing:12) { ForEach(Array(blocks.enumerated()),id:\.offset) { _, block in
            if block.code { VStack(alignment:.leading,spacing:0) {
                HStack { Kicker(block.language.isEmpty ? "Code" : block.language); Spacer(); CopyControl(text:block.lines.joined(separator:"\n"),label:"Copy code") }.padding(.horizontal,12)
                Divider(); ScrollView(.horizontal) { Text(verbatim:block.lines.joined(separator:"\n")).font(.system(.callout,design:.monospaced)).textSelection(.enabled).padding(12) }
            }.background(Ink.surface, in: RoundedRectangle(cornerRadius: 14)) } else { Text(inline(block.lines)).font(.system(.body, design: .serif)).lineSpacing(5).textSelection(.enabled).fixedSize(horizontal:false,vertical:true) }
        } }.frame(maxWidth:.infinity,alignment:.leading).animation(motion.selection,value:blocks.count)
    }
}
