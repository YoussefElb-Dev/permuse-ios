import SwiftUI

/// Stream as plain text in MessageRow. Only a finished (or stopped) reply comes here.
struct AnswerView: View {
    let text: String
    var entry: Entry?
    var readingSize: ChatReadingSize = .standard
    let style: ReadingStyle
    @EnvironmentObject private var studio: Studio
    @State private var opened: Citation?

    init(text: String, entry: Entry? = nil, readingSize: ChatReadingSize = .standard, style: ReadingStyle = ReadingStyle()) {
        self.text = text
        self.entry = entry
        self.readingSize = readingSize
        self.style = style
    }

    private struct Citation: Identifiable {
        let id: String
        let file: SourceFile
        let page: Int
        var label: String { "\(id) · \(file.name)" }
    }

    private var citations: [Citation] {
        guard text.contains(" p.") else { return [] }
        let files = studio.bench.files
        var found = Set<String>()
        return text.matches(of: #/\[([A-Fa-f0-9]{8}) p\.(\d+)\]/#).compactMap { match in
            let tag = String(match.1).lowercased()
            guard let number = Int(match.2), number > 0, let file = files.first(where: { $0.tag.lowercased() == tag }),
                  number <= file.pages.count else { return nil }
            let label = "[\(file.tag) p.\(number)]"
            guard found.insert(label).inserted else { return nil }
            return Citation(id: label, file: file, page: number - 1)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: style.blockSpacing) {
            AnswerContent(text: text, entryID: entry?.id, readingSize: readingSize, style: style) { code in
                if let entry { studio.bookmark(entry, text: code) }
            }.equatable()
            let hits = citations
            if !hits.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Sources").font(.caption.weight(.semibold)).foregroundStyle(Ink.muted).accessibilityAddTraits(.isHeader)
                    ForEach(hits) { hit in
                        Button { opened = hit } label: {
                            Label(hit.label, systemImage: "doc.text").font(.footnote).multilineTextAlignment(.leading)
                                .padding(.vertical, 4).frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(Press()).accessibilityLabel(hit.label)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(item: $opened) { hit in
            NavigationStack {
                SourceReader(source: hit.file, close: { opened = nil }, initialPage: hit.page, openOriginal: true)
                    .environmentObject(studio).toolbar { Button("Done") { opened = nil } }
            }
        }
    }
}

/// Keep finalized Markdown out of updates to the draft or a different, still-streaming answer.
struct AnswerContent: View, Equatable {
    let text: String
    let entryID: UUID?
    let readingSize: ChatReadingSize
    let style: ReadingStyle
    var imageMode = false
    let bookmark: (String) -> Void
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.text == rhs.text && lhs.entryID == rhs.entryID && lhs.readingSize == rhs.readingSize && lhs.style == rhs.style && lhs.imageMode == rhs.imageMode }

    private enum Block {
        case prose(String), heading(String, Int), code(String, String)
    }

    private var blocks: [Block] {
        var result: [Block] = [], lines: [String] = [], language = "", fence = ""
        func finishProse() {
            let paragraph = lines.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !paragraph.isEmpty { result.append(.prose(paragraph)) }
            lines.removeAll(keepingCapacity: true)
        }
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if !fence.isEmpty {
                if trimmed.hasPrefix(fence), trimmed.allSatisfy({ $0 == fence.first }) {
                    result.append(.code(language, lines.joined(separator: "\n")))
                    lines.removeAll(keepingCapacity: true); fence = ""
                } else { lines.append(line) }
            } else if let first = trimmed.first, first == "`" || first == "~", trimmed.prefix(while: { $0 == first }).count >= 3 {
                finishProse()
                fence = String(trimmed.prefix(while: { $0 == first }))
                language = trimmed.dropFirst(fence.count).trimmingCharacters(in: .whitespaces)
            } else {
                let hashes = line.prefix(while: { $0 == "#" }).count
                if (1...6).contains(hashes), line.dropFirst(hashes).first == " " {
                    finishProse(); result.append(.heading(String(line.dropFirst(hashes + 1)), hashes))
                } else { lines.append(line) }
            }
        }
        if fence.isEmpty { finishProse() }
        else { result.append(.code(language, lines.joined(separator: "\n"))) }
        return result
    }

    private func inline(_ source: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard var rich = try? AttributedString(markdown: source, options: options) else { return AttributedString(source) }
        // Model output is selectable prose, never a URL action or embedded remote content.
        let links = rich.runs.compactMap { $0.link == nil ? nil : $0.range }
        for range in links { rich[range].link = nil }
        return rich
    }

    var body: some View {
        VStack(alignment: .leading, spacing: style.blockSpacing) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .prose(let paragraph):
                    let content = inline(paragraph)
                    Text(content).font(readingSize.bodyFont).fontDesign(style.fontDesign)
                        .lineSpacing(style.lineSpacing(readingSize)).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(verbatim: String(content.characters)))
                        .accessibilityAddTraits(.isStaticText)
                case .heading(let title, let level):
                    Text(inline(title)).font(.system(level < 3 ? .title3 : .headline, design: .default, weight: .semibold))
                        .textSelection(.enabled).accessibilityAddTraits(.isHeader).fixedSize(horizontal: false, vertical: true)
                case .code(let language, let code):
                    if imageMode {
                        VStack(alignment: .leading, spacing: 8) {
                            if !language.isEmpty { Text(verbatim: language).font(.caption.bold()).foregroundStyle(Ink.accent) }
                            Text(verbatim: code).font(.system(.callout, design: .monospaced))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Ink.raised, in: RoundedRectangle(cornerRadius: 12))
                    } else {
                        AnswerCode(language: language, code: code, canBookmark: entryID != nil, bookmark: { bookmark(code) })
                    }
                }
            }
        }
    }
}

private struct AnswerCode: View {
    let language: String
    let code: String
    let canBookmark: Bool
    let bookmark: () -> Void
    @Environment(\.dynamicTypeSize) private var type
    @State private var collapsed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                Button { collapsed.toggle() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                        Text(verbatim: language.isEmpty ? "Code" : language).lineLimit(2)
                    }.font(.footnote.weight(.semibold)).foregroundStyle(Ink.muted)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }.accessibilityLabel(collapsed ? "Expand code" : "Collapse code").accessibilityValue(language)
                HStack(spacing: 4) {
                    if canBookmark {
                        Button(action: bookmark) { Image(systemName: "bookmark").frame(minWidth: 44, minHeight: 44) }
                            .buttonStyle(Press()).accessibilityLabel("Bookmark code")
                    }
                    CopyControl(text: code, label: "Copy code")
                }
            }.padding(.horizontal, 12).padding(.top, type.isAccessibilitySize ? 8 : 0)
            if !collapsed {
                Divider()
                ScrollView(.horizontal) {
                    Text(verbatim: code).font(.system(.callout, design: .monospaced)).lineSpacing(3)
                        .fixedSize(horizontal: true, vertical: false).textSelection(.enabled).padding(12)
                }.scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            }
        }.panel(Ink.surface, radius: 12)
    }
}