import SwiftUI
import PDFKit
import QuickLook
import UniformTypeIdentifiers

struct SourceShelf: View {
    @EnvironmentObject var studio: Studio
    let project: UUID?
    let close: () -> Void
    @State private var picking = false
    @State private var importing = false
    @State private var message: String?

    private var files: [SourceFile] {
        studio.bench.files.filter { project == nil || $0.project == project }
    }
    var body: some View {
        List {
            Section {
                Button(importing ? "Importing…" : "Import from Files") { picking = true }.disabled(importing)
                NavigationLink("Bring a webpage into chat") { ArticleDraft(project:project,close:close) }
                Text("Import files up to 32 MB each. Preview originals, then select extracted text or attach a supported image. Each file shows what can be sent to your model.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(files) { source in
                NavigationLink { SourceReader(source:source,close:close) } label: {
                    VStack(alignment:.leading,spacing:5) {
                        Text(source.name)
                        Text(source.kind + " · " + source.detail).font(.caption).foregroundStyle(.secondary)
                    }
                }.swipeActions {
                    Button("Delete",role:.destructive) { studio.deleteSource(source) }
                }
            }
        }.folioForm().navigationTitle("Files")
        .fileImporter(isPresented:$picking,allowedContentTypes:[.item],allowsMultipleSelection:true) { result in
            switch result {
            case .success(let urls):
                importing = true
                Task {
                    defer { importing = false }
                    var failures: [String] = []
                    for url in urls {
                        do {
                            let folder = studio.disk.folder
                            let scope = url.startAccessingSecurityScopedResource()
                            defer { if scope { url.stopAccessingSecurityScopedResource() } }
                            let source = try await Task.detached(priority:.userInitiated) {
                                try SourceImport.read(url,project:project,folder:folder)
                            }.value
                            do {try studio.commitSource(source)} catch {try? FileManager.default.removeItem(at:SourceImport.location(source,folder:folder).deletingLastPathComponent());throw error}
                        } catch { failures.append(url.lastPathComponent + " — " + error.localizedDescription) }
                    }
                    if !failures.isEmpty { message = failures.joined(separator:"\n") }
                }
            case .failure(let error): message = error.localizedDescription
            }
        }
        .alert("File import",isPresented:Binding(get:{message != nil},set:{if !$0 {message=nil}})) {
            Button("OK") {}
        } message: { Text(message ?? "") }
    }
}

struct SourceReader: View {
    @EnvironmentObject var studio: Studio
    @Environment(\.scenePhase) private var phase
    @StateObject private var photoImporter = ChatPhotoImporter()
    let source: SourceFile
    let close: () -> Void
    var initialPage = 0
    @State private var selected = Set<Int>()
    @State private var preview = false
    var openOriginal = false
    @State private var pageCount = 0
    @State private var page = 0
    @State private var message: String?

    private var original: URL { SourceImport.location(source,folder:studio.disk.folder) }
    var body: some View {
        Group { if !studio.canAccess(source.project) { Text("Unlock this project to read the file.") } else { content } }
    }
    private var content: some View {
        List {
            Section {
                Text(source.detail).font(.footnote)
                Button("Preview original") { preview=true }
                ShareLink("Share original file",item:original)
                Button("Attach original file to draft") {
                    do {
                        let mime = UTType(filenameExtension:original.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                        studio.uploadDraft = UploadContent(name:source.name,mime:mime,data:try Data(contentsOf:original,options:.mappedIfSafe)); close()
                    } catch { message = error.localizedDescription }
                }.disabled(studio.routeProvider?.fileParts != true)
                Text(studio.routeProvider?.fileParts == true ? "Original files can include metadata. Permuse converts HEIC and other unsupported raster formats to JPEG for chat." : "For providers that accept file inputs, turn on Accept original file attachments in provider settings. Otherwise use the extracted content below.").font(.footnote).foregroundStyle(.secondary)
                if source.kind == "Image" || source.kind == "PDF" {
                    if source.kind == "PDF" {
                        Stepper("Page \(page+1)",value:$page,in:0...max(0,pageCount-1))
                    }
                    Button(photoImporter.busy ? "Preparing photo…" : source.kind == "Image" ? "Attach image to draft" : "Attach selected PDF page as image") { attach() }
                        .disabled(photoImporter.busy || studio.availablePhotoSlots == 0 || !studio.pendingPhotoImports.isEmpty)
                    Text("For vision, use Attach image to draft. It removes metadata and resizes the photo. An original image can include location and other private metadata.").font(.caption).foregroundStyle(.secondary)
                }
            }
            if !source.pages.isEmpty {
                Section("Select content to include") {
                    ForEach(source.pages.indices,id:\.self) { index in
                        Toggle(isOn:Binding(get:{selected.contains(index)},set:{if $0 {selected.insert(index)} else {selected.remove(index)}})) {
                            VStack(alignment:.leading,spacing:6) {
                                Text("\(source.tag) · \(source.kind == "PDF" ? "Page" : "Section") \(index+1)").font(.caption.weight(.semibold))
                                Text(verbatim:source.pages[index].isEmpty ? "No text extracted" : source.pages[index]).font(.callout).textSelection(.enabled)
                                if source.kind == "PDF" { Button("Open page \(index+1)") { page=index; preview=true }.buttonStyle(.borderless) }
                            }
                        }.disabled(source.pages[index].isEmpty)
                    }
                }
                Section {
                    Button("Add selected text to draft") { addText() }.disabled(selected.isEmpty)
                    Text("The composer stays editable. Send the question after reviewing the selected text.").font(.footnote).foregroundStyle(.secondary)
                }
            }
        }.folioForm().navigationTitle(source.name).navigationBarTitleDisplayMode(.inline)
        .onChange(of: phase) { _, phase in if phase == .background { photoImporter.cancel() } }
        .onChange(of: studio.privacyEpoch) { _, _ in photoImporter.cancel() }
        .onChange(of: studio.library.lastThread) { _, _ in photoImporter.cancel() }
        .onChange(of: photoImporter.failure) { _, failure in if let failure { message = failure } }
        .onDisappear { photoImporter.cancel() }
        .onAppear { if source.kind == "PDF" {pageCount = PDFDocument(url:original)?.pageCount ?? 0}; page=initialPage; if openOriginal && source.kind == "PDF" {preview=true} }
        .sheet(isPresented:$preview) {
            NavigationStack {
                Group {
                    if source.kind == "PDF" { PDFPageView(url:original,page:page) }
                    else { OriginalPreview(url:original) }
                }.navigationTitle(source.name).navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("Done") { preview=false } }
            }
        }
        .alert("Source file",isPresented:Binding(get:{message != nil},set:{if !$0 {message=nil}})) {Button("OK") {}} message:{Text(message ?? "")}
    }
    private func addText() {
        guard studio.canAccess(source.project) else {return}
        let context = selected.sorted().map { source.excerpt($0) }.joined(separator:"\n\n")
        let passage = "[Source: " + source.name + "]\nUse the selected source text as reference. Cite claims using [" + source.tag + " p.N] with its page or section number.\n" + context
        let next = studio.draft + (studio.draft.isEmpty ? "" : "\n\n") + passage
        guard next.utf8.count <= 100_000 else { message="Select fewer pages to keep the message under 100 KB."; return }
        studio.draft=next; close()
    }
    private func attach() {
        guard studio.canAccess(source.project), phase == .active else {return}
        do {
            let target = try ChatPhotoImportTarget(studio: studio)
            let url = original, pdfPage = source.kind == "PDF" ? page : nil
            photoImporter.start(target: target, count: 1, studio: studio, load: {
                try await ChatPhotoImport.source(url, pdfPage: pdfPage)
            }, finished: close)
        } catch {message=error.localizedDescription}
    }
}
struct PDFPageView: UIViewRepresentable {
    let url:URL; let page:Int
    func makeUIView(context:Context)->PDFView { let view=PDFView();view.autoScales=true;view.document=PDFDocument(url:url);if let p=view.document?.page(at:page){view.go(to:p)};return view }
    func updateUIView(_ uiView:PDFView,context:Context) {}
}
struct OriginalPreview: UIViewControllerRepresentable {
    let url:URL
    final class Coordinator:NSObject,QLPreviewControllerDataSource {
        let url:URL
        init(_ url:URL){self.url=url}
        func numberOfPreviewItems(in controller:QLPreviewController)->Int {1}
        func previewController(_ controller:QLPreviewController,previewItemAt index:Int)->QLPreviewItem {url as NSURL}
    }
    func makeCoordinator()->Coordinator {Coordinator(url)}
    func makeUIViewController(context:Context)->QLPreviewController {let c=QLPreviewController();c.dataSource=context.coordinator;return c}
    func updateUIViewController(_ uiViewController:QLPreviewController,context:Context) {}
}
struct ArticleDraft: View {
    @EnvironmentObject var studio: Studio
    let project:UUID?;let close:()->Void
    @State private var url=""
    @State private var paragraphs:[String]=[]
    @State private var fetchedURL=""
    @State private var selected=Set<Int>()
    @State private var busy=false
    @State private var message=""
    var body:some View {
        List {
            TextField("https://…",text:$url).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button(busy ? "Reading…" : "Read webpage") { fetch() }.disabled(busy)
            if !message.isEmpty {Text(message).font(.footnote)}
            ForEach(paragraphs.indices,id:\.self) {index in
                Toggle(isOn:Binding(get:{selected.contains(index)},set:{if $0{selected.insert(index)}else{selected.remove(index)}})) {Text(verbatim:paragraphs[index])}
            }
            if !paragraphs.isEmpty {Button("Add selected paragraphs") {add()}.disabled(selected.isEmpty)}
        }.folioForm().navigationTitle("Webpage").onAppear {if let shared=URL(string:studio.draft),shared.scheme=="https"{url=studio.draft}}
    }
    private func fetch(){busy=true;message="";paragraphs=[];selected=[];Task{defer{busy=false};do{let target=url; paragraphs=try await SourceImport.article(target);fetchedURL=target;selected=[];if paragraphs.isEmpty{message="No readable paragraphs. Share selected text from Safari."}}catch{message=error.localizedDescription}}}
    private func add(){let text="[Source: \(fetchedURL)]\n"+selected.sorted().map{paragraphs[$0]}.joined(separator:"\n\n");let next=studio.draft+(studio.draft.isEmpty ? "":"\n\n")+text;guard next.utf8.count<=100_000 else{message="Choose fewer paragraphs to stay under 100 KB.";return};studio.draft=next;close()}
}
