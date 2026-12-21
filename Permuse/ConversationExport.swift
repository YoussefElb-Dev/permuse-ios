import CoreText
import UIKit
import UniformTypeIdentifiers

/// A text-only snapshot. No drafts, system instructions, diagnostics or media bytes.
struct ConversationExport: Sendable {
    enum Format: String, CaseIterable, Sendable {
        case pdf, docx, csv, pptx

        var label: String {
            switch self {
            case .pdf: return "PDF"
            case .docx: return "Word (.docx)"
            case .csv: return "CSV"
            case .pptx: return "PowerPoint (.pptx)"
            }
        }

        var type: UTType { UTType(filenameExtension: rawValue) ?? .data }
    }

    struct Message: Sendable {
        let speaker: String
        let text: String
    }

    let title: String
    let messages: [Message]

    init(_ thread: ChatThread) {
        title = thread.title
        messages = thread.messages.compactMap { entry in
            guard entry.role != .system, entry.state == .complete, !entry.text.isEmpty else { return nil }
            return Message(speaker: entry.role == .user ? "You" : "Assistant", text: entry.text)
        }
    }

    func data(_ format: Format) throws -> Data {
        guard !messages.isEmpty else { throw LocalFailure("No message text to export.") }
        switch format {
        case .pdf: return try pdf()
        case .docx: return try ConversationOffice.word(self)
        case .pptx: return try ConversationOffice.slides(self)
        case .csv:
            var csv = "\u{feff}Conversation,Speaker,Message\r\n"
            for message in messages {
                try Task.checkCancellation()
                csv += [title, message.speaker, message.text].map(Self.csvField).joined(separator: ",") + "\r\n"
            }
            return Data(csv.utf8)
        }
    }

    static func csvField(_ text: String) -> String {
        // Quoting alone does not prevent spreadsheet formula evaluation.
        let first = text.unicodeScalars.first { !CharacterSet.whitespacesAndNewlines.union(.controlCharacters).contains($0) }
        let prefix = first.map { "=+-@＝＋－＠".unicodeScalars.contains($0) } == true ? "'" : ""
        return "\"" + prefix + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private func pdf() throws -> Data {
        let text = NSMutableAttributedString(string: "")
        func append(_ value: String, _ font: UIFont) {
            text.append(NSAttributedString(string: value + "\n", attributes: [.font: font, .foregroundColor: UIColor.black]))
        }
        append(title + "\n", .boldSystemFont(ofSize: 22))
        for message in messages {
            try Task.checkCancellation()
            append(message.speaker, .boldSystemFont(ofSize: 13))
            append(message.text + "\n", .systemFont(ofSize: 12))
        }
        let page = CGRect(x: 0, y: 0, width: 612, height: 792)
        let path = CGPath(rect: page.insetBy(dx: 44, dy: 44), transform: nil)
        let framesetter = CTFramesetterCreateWithAttributedString(text as CFAttributedString)
        var offset = 0
        let data = UIGraphicsPDFRenderer(bounds: page).pdfData { renderer in
            while offset < text.length && !Task.isCancelled {
                let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: offset, length: 0), path, nil)
                let length = CTFrameGetVisibleStringRange(frame).length
                guard length > 0 else { break }
                renderer.beginPage()
                let context = renderer.cgContext
                context.saveGState()
                context.textMatrix = .identity
                context.translateBy(x: 0, y: page.height)
                context.scaleBy(x: 1, y: -1)
                CTFrameDraw(frame, context)
                context.restoreGState()
                offset += length
            }
        }
        try Task.checkCancellation()
        guard offset == text.length else { throw LocalFailure("Could not lay out this conversation as PDF.") }
        return data
    }
}
