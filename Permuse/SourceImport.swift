import Foundation
import UIKit
import UniformTypeIdentifiers
import PDFKit
import ZIPFoundation

struct XMLWords: Sendable {
    final class Reader: NSObject, XMLParserDelegate {
        var text=""; var active=0; var index=""; var shared:[String]=[]; var usingIndex=false
        func parser(_ parser: XMLParser,didStartElement name:String,namespaceURI:String?,qualifiedName:String?,attributes:[String:String]) {
            let n=name.components(separatedBy:":").last ?? name
            if n == "c" {usingIndex = attributes["t"] == "s"; index=""}
            if ["t","v","p","h"].contains(n) {active += 1}
        }
        func parser(_ parser:XMLParser,foundCharacters s:String){guard active>0 else{return};if usingIndex{index += s}else{text += s};if text.utf8.count>260_000 || index.count>200 {parser.abortParsing()} }
        func parser(_ parser:XMLParser,didEndElement name:String,namespaceURI:String?,qualifiedName:String?) {let n=name.components(separatedBy:":").last ?? name;if ["t","v","p","h"].contains(n){active=max(0,active-1)};if n=="c" {if usingIndex,let i=Int(index),shared.indices.contains(i){text += shared[i]};usingIndex=false;text += "\t"};if ["p","row","h"].contains(n){text += "\n"} }
    }
}
enum SourceImport {
    static func location(_ f: SourceFile, folder:URL)->URL { folder.appendingPathComponent("Sources",isDirectory:true).appendingPathComponent(f.id.uuidString,isDirectory:true).appendingPathComponent(f.name) }
    static func read(_ url: URL, project:UUID?,folder:URL) throws -> SourceFile {
        let scope=url.startAccessingSecurityScopedResource();defer{if scope{url.stopAccessingSecurityScopedResource()}}
        let attrs=try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey]);guard attrs.isRegularFile==true,(attrs.fileSize ?? Int.max)<=32_000_000 else{throw LocalFailure("Choose a single file up to 32 MB.")}
        let data=try Data(contentsOf:url,options:.mappedIfSafe);guard data.count<=32_000_000 else{throw LocalFailure("File exceeds 32 MB.")}
        let name=url.lastPathComponent;var f=SourceFile(name:name,project:project,pages:[],kind:"Original",detail:"Original file retained. Preview or share it; no content was extracted for the model.")
        let ext=url.pathExtension.lowercased();let type=UTType(filenameExtension:ext)
        var chunks:[String]=[];var bytes=0
        func add(_ text:String){guard bytes<240_000 else{return};let bounded=String(decoding:text.utf8.prefix(240_000-bytes),as:UTF8.self);bytes += bounded.utf8.count;chunks.append(bounded)}
        if ext=="pdf",let pdf=PDFDocument(data:data) {f.kind="PDF";for i in 0..<min(150,pdf.pageCount) {guard bytes<240_000,let page=pdf.page(at:i) else{break};add(page.string ?? "")};f.detail="Indexed \(chunks.count) of \(pdf.pageCount) pages. Pages without selectable text can be attached as images."}
        else if type?.conforms(to:.image)==true,let _=try? ImagePrompt.prepare(data){f.kind="Image";f.detail="Can be attached to a question for a vision model."}
        else if ["docx","pptx","xlsx","odt","ods","odp","epub","zip"].contains(ext),let zip=try? Archive(url: url, accessMode: .read, pathEncoding: nil){
            f.kind="Archive"; var inflated=0;let entries=Array(zip.prefix(2500));let names=entries.map(\.path)
            func xml(_ entry:ZIPFoundation.Entry)throws->Data{guard entry.uncompressedSize<=3_000_000,inflated+Int(entry.uncompressedSize)<=12_000_000 else{throw LocalFailure("Document expansion limit reached.")};var part=Data();_ = try zip.extract(entry){chunk in guard part.count+chunk.count<=3_000_000 else{throw LocalFailure("Document is too large.")};part.append(chunk)};inflated += part.count;return part}
            var strings:[String]=[]
            if let entry=zip["xl/sharedStrings.xml"],let d=try? xml(entry),let str=String(data:d,encoding:.utf8) {strings=str.components(separatedBy:"</si>").map {plainHTML($0)}}
            for e in entries.sorted(by:{$0.path.localizedStandardCompare($1.path) == .orderedAscending}) where bytes<240_000 && chunks.count<150 {
                let n=e.path;guard n=="word/document.xml" || n=="content.xml" || (n.hasPrefix("ppt/slides/slide") && n.hasSuffix(".xml")) || (n.hasPrefix("xl/worksheets/sheet") && n.hasSuffix(".xml")) || (ext=="epub" && (n.hasSuffix(".xhtml") || n.hasSuffix(".html"))) else{continue};guard let d=try? xml(e) else{continue}
                if ext=="epub" {add(plainHTML(String(decoding:d,as:UTF8.self)))} else {let r=XMLWords.Reader();r.shared=strings;let parser=XMLParser(data:d);parser.delegate=r;parser.shouldResolveExternalEntities=false;_ = parser.parse();add(r.text)}
            };if chunks.isEmpty{add(names.prefix(300).joined(separator:"\n"));f.detail="Archive listing only; file contents are not included."}else{f.kind="Document";f.detail="Extracted text, cells or slides. Layout and embedded media remain in the original."}
        }else if ext=="rtf",let rich=try? NSAttributedString(data:data,options:[.documentType:NSAttributedString.DocumentType.rtf],documentAttributes:nil){add(rich.string);f.kind="Text"}
        else {var value=String(data:data,encoding:.utf8);if data.starts(with:[0xff,0xfe]) || data.starts(with:[0xfe,0xff]){value=String(data:data,encoding:.utf16)};if let v=value,!v.isEmpty,!v.unicodeScalars.prefix(5000).contains(where:{$0.value<32 && ![9,10,13].contains($0.value)}){add(["html","htm"].contains(ext) ? plainHTML(v):v);f.kind="Text"}}
        if f.kind=="Text"{f.detail="Extracted text. Up to 240 KB is indexed."};f.pages=chunks;let dest=location(f,folder:folder);var dir=dest.deletingLastPathComponent();try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true,attributes:[.protectionKey:FileProtectionType.complete]);var vals=URLResourceValues();vals.isExcludedFromBackup=true;try dir.setResourceValues(vals);try data.write(to:dest,options:[.atomic,.completeFileProtection]);return f
    }
    static func plainHTML(_ s:String)->String {
        s.replacingOccurrences(of:#"(?is)<(script|style|nav|header|footer)\b[^>]*>.*?</\1\s*>"#,with:"",options:.regularExpression).replacingOccurrences(of:#"(?i)</(p|div|li|h[1-6]|article|section)>|<br\s*/?>"#,with:"\n",options:.regularExpression).replacingOccurrences(of:#"<[^>]+>"#,with:"",options:.regularExpression).replacingOccurrences(of:"&amp;",with:"&").replacingOccurrences(of:"&lt;",with:"<").replacingOccurrences(of:"&gt;",with:">").replacingOccurrences(of:"&quot;",with:"\"").replacingOccurrences(of:"&nbsp;",with:" ")
    }
    static func article(_ raw:String) async throws -> [String] {
        guard let url=URL(string:raw),url.scheme?.lowercased()=="https",url.host != nil,url.user==nil,url.password==nil else{throw LocalFailure("Enter an HTTPS article URL.")}
        try RequestPolicy.checkNetwork()
        let session=URLSession(configuration:.ephemeral,delegate:NoRedirect(),delegateQueue:nil);defer{session.invalidateAndCancel()};var req=URLRequest(url:url);req.timeoutInterval=25
        let (stream,resp)=try await session.bytes(for:req);guard let http=resp as? HTTPURLResponse,(200..<300).contains(http.statusCode),["text/html","application/xhtml+xml","text/plain"].contains(http.mimeType ?? "") else{throw LocalFailure("Open the final article link or share selected text from Safari.")};var d=Data();for try await byte in stream{guard d.count<2_000_000 else{throw LocalFailure("Article exceeds 2 MB.")};d.append(byte)};return Array(plainHTML(String(decoding:d,as:UTF8.self)).components(separatedBy:.newlines).map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}.filter{!$0.isEmpty}.prefix(300))
    }
}
