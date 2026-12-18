import Foundation
import ZIPFoundation

/// Transitional Office Open XML. Every relationship points to another part in
/// this archive. No HTML, external references, or staging files on disk.
enum ConversationOffice {
    private static let rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    private static let namespaces = #"xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="\#(rel)""#

    private static func escaped(_ text: String) -> String {
        var value = ""
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 38: value += "&amp;"
            case 60: value += "&lt;"
            case 62: value += "&gt;"
            case 9, 10, 13, 32...0xD7FF, 0xE000...0xFFFD, 0x10000...0x10FFFF:
                value.unicodeScalars.append(scalar)
            default: continue
            }
        }
        return value
    }

    private static func relationships(_ targets: [(String, String)]) -> String {
        let links = targets.enumerated().map { index, item in
            #"<Relationship Id="rId\#(index + 1)" Type="\#(rel)/\#(item.0)" Target="\#(item.1)"/>"#
        }.joined()
        return #"<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\#(links)</Relationships>"#
    }

    private struct Package {
        var parts: [String: String] = [:]
        var overrides = ""

        mutating func add(_ name: String, _ type: String, _ xml: String) {
            parts[name] = xml
            overrides += #"<Override PartName="/\#(name)" ContentType="application/vnd.openxmlformats-officedocument.\#(type)+xml"/>"#
        }

        mutating func finish(root: String) throws -> Data {
            parts["_rels/.rels"] = ConversationOffice.relationships([("officeDocument", root)])
            parts["[Content_Types].xml"] = """
            <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
            <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
            <Default Extension="xml" ContentType="application/xml"/>\(overrides)</Types>
            """
            let archive = try Archive(data: Data(), accessMode: .create)
            for (path, xml) in parts {
                try Task.checkCancellation()
                let bytes = Data(xml.utf8)
                try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(bytes.count), compressionMethod: .deflate) { offset, count in
                    let start = Int(offset)
                    return bytes.subdata(in: start..<min(start + count, bytes.count))
                }
            }
            guard let bytes = archive.data else { throw LocalFailure("Could not finish the Office document.") }
            return bytes
        }
    }

    static func word(_ chat: ConversationExport) throws -> Data {
        func paragraph(_ text: String, size: Int, heading: Bool = false) -> String {
            let bold = heading ? "<w:b/>" : ""
            let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { line in
                line.split(separator: "\t", omittingEmptySubsequences: false).map {
                    #"<w:t xml:space="preserve">\#(escaped(String($0)))</w:t>"#
                }.joined(separator: "<w:tab/>")
            }.joined(separator: "<w:br/>")
            return #"<w:p><w:r><w:rPr>\#(bold)<w:sz w:val="\#(size)"/></w:rPr>\#(lines)</w:r></w:p>"#
        }
        var content = paragraph(chat.title, size: 40, heading: true)
        for message in chat.messages {
            try Task.checkCancellation()
            content += paragraph(message.speaker, size: 26, heading: true)
            content += paragraph(message.text, size: 22)
        }
        var package = Package()
        package.add("word/document.xml", "wordprocessingml.document.main", """
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
        <w:body>\(content)<w:sectPr><w:pgSz w:w="12240" w:h="15840"/></w:sectPr></w:body></w:document>
        """)
        return try package.finish(root: "word/document.xml")
    }

    private static let group = """
    <p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>
    <p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr>
    """

    static func slides(_ chat: ConversationExport) throws -> Data {
        var package = Package()
        package.add("ppt/theme/theme1.xml", "theme", theme)
        package.add("ppt/slideMasters/slideMaster1.xml", "presentationml.slideMaster", """
        <p:sldMaster \(namespaces)><p:cSld><p:spTree>\(group)</p:spTree></p:cSld>
        <p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" accent2="accent2" accent3="accent3" accent4="accent4" accent5="accent5" accent6="accent6" hlink="hlink" folHlink="folHlink"/>
        <p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rId1"/></p:sldLayoutIdLst></p:sldMaster>
        """)
        package.parts["ppt/slideMasters/_rels/slideMaster1.xml.rels"] = relationships([
            ("slideLayout", "../slideLayouts/slideLayout1.xml"), ("theme", "../theme/theme1.xml")
        ])
        package.add("ppt/slideLayouts/slideLayout1.xml", "presentationml.slideLayout", """
        <p:sldLayout \(namespaces) type="blank" preserve="1"><p:cSld name="Blank"><p:spTree>\(group)</p:spTree></p:cSld>
        <p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>
        """)
        package.parts["ppt/slideLayouts/_rels/slideLayout1.xml.rels"] = relationships([("slideMaster", "../slideMasters/slideMaster1.xml")])
        var targets = [("slideMaster", "slideMasters/slideMaster1.xml")]
        var ids = ""
        func append(_ heading: String, _ body: String) throws {
            try Task.checkCancellation()
            let index = targets.count
            guard index <= 1000 else { throw LocalFailure("Over 1,000 slides. Choose Word or CSV instead.") }
            let name = "slides/slide\(index).xml"
            targets.append(("slide", name))
            ids += #"<p:sldId id="\#(255 + index)" r:id="rId\#(index + 1)"/>"#
            package.add("ppt/" + name, "presentationml.slide", slide(heading, body))
            package.parts["ppt/slides/_rels/slide\(index).xml.rels"] = relationships([("slideLayout", "../slideLayouts/slideLayout1.xml")])
        }
        try append("Conversation", chat.title)
        for message in chat.messages {
            // Budget newlines as full rows, not a single character. Split only at
            // grapheme boundaries; PowerPoint handles final wrapping and fitting.
            var chunk = "", rows = 1
            for character in message.text {
                if chunk.utf8.count >= 480 || rows > 10 {
                    try append(message.speaker, chunk)
                    chunk = ""; rows = 1
                }
                chunk.append(character)
                if character.isNewline { rows += 1 }
            }
            if !chunk.isEmpty { try append(message.speaker, chunk) }
        }
        package.parts["ppt/_rels/presentation.xml.rels"] = relationships(targets)
        package.add("ppt/presentation.xml", "presentationml.presentation.main", """
        <p:presentation \(namespaces)><p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rId1"/></p:sldMasterIdLst>
        <p:sldIdLst>\(ids)</p:sldIdLst><p:sldSz cx="12192000" cy="6858000" type="screen16x9"/>
        <p:notesSz cx="6858000" cy="9144000"/></p:presentation>
        """)
        return try package.finish(root: "ppt/presentation.xml")
    }

    private static func slide(_ heading: String, _ body: String) -> String {
        let paragraphs = body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map {
            #"<a:p><a:r><a:rPr sz="1800"><a:solidFill><a:srgbClr val="182D35"/></a:solidFill></a:rPr><a:t>\#(escaped(String($0)))</a:t></a:r></a:p>"#
        }.joined()
        return """
        <p:sld \(namespaces)><p:cSld><p:bg><p:bgPr><a:solidFill><a:srgbClr val="FAFAF6"/></a:solidFill></p:bgPr></p:bg>
        <p:spTree>\(group)<p:sp><p:nvSpPr><p:cNvPr id="2" name="Transcript"/><p:cNvSpPr txBox="1"/><p:nvPr/></p:nvSpPr>
        <p:spPr><a:xfrm><a:off x="635000" y="381000"/><a:ext cx="10922000" cy="6096000"/></a:xfrm>
        <a:prstGeom prst="rect"><a:avLst/></a:prstGeom><a:noFill/></p:spPr>
        <p:txBody><a:bodyPr wrap="square"><a:normAutofit/></a:bodyPr><a:lstStyle/>
        <a:p><a:pPr><a:spcAft><a:spcPts val="1200"/></a:spcAft></a:pPr><a:r><a:rPr sz="2800" b="1"><a:solidFill><a:srgbClr val="216856"/></a:solidFill></a:rPr>
        <a:t>\(escaped(heading))</a:t></a:r></a:p>\(paragraphs)</p:txBody></p:sp></p:spTree></p:cSld>
        <p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>
        """
    }

    private static let theme: String = {
        let names = ["dk1", "lt1", "dk2", "lt2", "accent1", "accent2", "accent3", "accent4", "accent5", "accent6", "hlink", "folHlink"]
        let colors = ["182D35", "FFFFFF", "344351", "FAFAF6", "216856", "417397", "94502A", "D7BC67", "71897C", "545296", "205BC4", "943E90"]
        let scheme = zip(names, colors).map { name, color in
            #"<a:\#(name)><a:srgbClr val="\#(color)"/></a:\#(name)>"#
        }.joined()
        let fonts = #"<a:latin typeface="Arial"/><a:ea typeface=""/><a:cs typeface=""/>"#
        let fill = #"<a:solidFill><a:schemeClr val="phClr"/></a:solidFill>"#
        let fills = String(repeating: fill, count: 3)
        let lines = String(repeating: "<a:ln>\(fill)</a:ln>", count: 3)
        let effects = String(repeating: "<a:effectStyle><a:effectLst/></a:effectStyle>", count: 3)
        return """
        <a:theme xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" name="Permuse"><a:themeElements>
        <a:clrScheme name="Permuse">\(scheme)</a:clrScheme>
        <a:fontScheme name="Permuse"><a:majorFont>\(fonts)</a:majorFont><a:minorFont>\(fonts)</a:minorFont></a:fontScheme>
        <a:fmtScheme name="Permuse"><a:fillStyleLst>\(fills)</a:fillStyleLst><a:lnStyleLst>\(lines)</a:lnStyleLst>
        <a:effectStyleLst>\(effects)</a:effectStyleLst><a:bgFillStyleLst>\(fills)</a:bgFillStyleLst></a:fmtScheme>
        </a:themeElements></a:theme>
        """
    }()
}
