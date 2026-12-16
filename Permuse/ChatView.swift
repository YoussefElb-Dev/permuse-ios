import SwiftUI
import PhotosUI
import CoreTransferable
import ImageIO
import UIKit
import UniformTypeIdentifiers

struct ChatView: View {
    @EnvironmentObject var studio: Studio
    @Environment(\.accessibilityReduceMotion) var reduced
    @Environment(\.dynamicTypeSize) var type
    @FocusState private var composing: Bool
    @State private var routeSheet = false
    @State private var follow = true
    @State private var atEnd = true
    @State private var pulse = 0
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var importingImages = false
    @State private var imageImportTask: Task<Void,Never>?
    @State private var imageError: String?
    @State private var photoPickerPresented = false
    @State private var choosingPhotoSource = false
    @State private var filePickerPresented = false
    @State private var photoImportTarget: PhotoImportTarget?
    @State private var fileImportTarget: PhotoImportTarget?
    @State private var imageImportToken: UUID?
    @State private var draftRevision = UUID()
    @State private var routeRevision = UUID()
    var body: some View {
        VStack(spacing:0) {
            if let thread = studio.thread { transcript(thread) } else { welcome }
        }.canvas().safeAreaInset(edge:.bottom,spacing:0) { composer }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement:.topBarLeading) { HStack(spacing:8) { Seal(size:29); Text("Permuse").font(.headline) }.accessibilityElement(children:.combine) }
            ToolbarItem(placement:.topBarTrailing) { Button { cancelImageImport(); composing = false; studio.newChat(); follow = true } label: { Image(systemName:"square.and.pencil").frame(minWidth:44,minHeight:44) }.accessibilityLabel("New conversation").accessibilityIdentifier("newChat") }
        }.toolbarBackground(Ink.canvas,for:.navigationBar).toolbarBackground(.visible,for:.navigationBar)
        .sheet(isPresented:$routeSheet) { RouteSheet().environmentObject(studio).presentationDragIndicator(.visible) }
        .sensoryFeedback(.impact(weight:.light),trigger:pulse)
        .onChange(of:studio.library.lastThread) { _,_ in follow = true; atEnd = true }
        .onChange(of:studio.draft) { _,_ in draftRevision = UUID(); invalidateImageImport() }
        .onChange(of:importRoute) { _,_ in routeRevision = UUID(); invalidateImageImport() }
        .onChange(of:photoItems) { _, items in importPhotos(items) }
        .onChange(of:studio.tab) { _, tab in if tab != .chat { cancelImageImport() } }
        .photosPicker(isPresented:$photoPickerPresented,selection:$photoItems,maxSelectionCount:max(1,ImageAttachment.maxPerTurn-studio.draftImages.count),matching:.images)
        .fileImporter(isPresented:$filePickerPresented,allowedContentTypes:[.image],allowsMultipleSelection:true, onCompletion:importFiles)
        .alert("Couldn’t add photo",isPresented:Binding(get:{imageError != nil},set:{if !$0 {imageError = nil}})) { Button("OK") { imageError = nil } } message:{ Text(imageError ?? "") }
    }
    private var welcome: some View {
        ScrollView { VStack(alignment:.leading,spacing:22) {
            VStack(alignment:.leading,spacing:14) {
                HStack { Kicker("01   /   Workspace"); Spacer(); Image(systemName:"circle.dotted").foregroundStyle(Ink.accent).accessibilityHidden(true) }
                Text("A place to think.").font(.system(.largeTitle,design:.serif)).accessibilityAddTraits(.isHeader)
                Text(studio.library.providers.isEmpty ? "Connect your own AI provider, then start with a question. Your conversations stay in this library." : "Start a conversation with the provider and model below.").font(.body).foregroundStyle(Ink.muted).fixedSize(horizontal:false,vertical:true)
            }
            if studio.library.providers.isEmpty {
                Button { studio.tab = .providers } label:{ ActionLabel(title:"Connect a provider",icon:"plus",filled:true) }.buttonStyle(Press()).accessibilityIdentifier("connectProvider")
            } else {
                VStack(alignment:.leading,spacing:6) { Kicker("Starting points"); suggestion("Untangle an idea", "Help me think through an idea. Ask one clarifying question to get started.", "scribble.variable"); suggestion("Make a plan", "Help me turn a goal into a practical plan. Start by asking me about the goal.", "list.bullet.indent") }
            }
        }.padding(.horizontal,22).padding(.vertical,24).frame(maxWidth:620) }.scrollDismissesKeyboard(.interactively)
    }
    private func suggestion(_ title:String,_ text:String,_ icon:String) -> some View {
        Button { studio.draft = text; composing = true; pulse += 1 } label: { HStack { Image(systemName:icon).foregroundStyle(Ink.accent).frame(width:24); Text(title).foregroundStyle(Ink.paper); Spacer(); Image(systemName:"arrow.up.left").foregroundStyle(Ink.muted) }.padding(.horizontal,13).frame(minHeight:46).panel(radius:12) }.buttonStyle(Press())
    }
    private func transcript(_ thread:ChatThread) -> some View {
        ScrollViewReader { proxy in
            ZStack(alignment:.bottomTrailing) {
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:24) {
                        Text(thread.title).font(.system(.title2,design:.serif)).accessibilityAddTraits(.isHeader)
                        ForEach(thread.messages) { entry in MessageRow(entry:entry,model:thread.route.model) }
                        Color.clear.frame(height:1).id("last").accessibilityHidden(true).onAppear { atEnd = true }.onDisappear { atEnd = false }
                    }.frame(maxWidth:640,alignment:.leading).padding(.horizontal,20).padding(.vertical,18)
                }.scrollDismissesKeyboard(.interactively)
                .simultaneousGesture(DragGesture(minimumDistance:18).onChanged { if $0.translation.height > 8 { follow = false } }.onEnded { if $0.translation.height < 0 && atEnd { follow = true } })
                .onAppear { proxy.scrollTo("last",anchor:.bottom) }
                .onChange(of:thread.id) { _,_ in proxy.scrollTo("last",anchor:.bottom) }
                .onChange(of:thread.messages.last?.text.count) { _,_ in if follow { proxy.scrollTo("last",anchor:.bottom) } }
                .onChange(of:thread.messages.count) { _,_ in follow = true; proxy.scrollTo("last",anchor:.bottom) }
                if !follow && !atEnd { Button { follow = true; withAnimation(reduced ? nil : .easeOut(duration:0.18)) { proxy.scrollTo("last",anchor:.bottom) } } label: { Image(systemName:"arrow.down").frame(width:44,height:44).panel(radius:22) }.padding(10).accessibilityLabel("Jump to latest message") }
            }
        }
    }
    private var routeTitle: String {
        if let t = studio.thread { return "\(studio.routeProvider?.name ?? t.route.providerName) · \(t.route.model)" }
        if let p = studio.routeProvider { return "\(p.name) · \(p.selected ?? "Choose model")" }; return "Choose a provider"
    }
    private var composer: some View {
        VStack(alignment:.leading,spacing:0) {
            Divider()
            VStack(alignment:.leading,spacing:0) {
                Button { composing = false; if studio.thread == nil && studio.library.providers.isEmpty { studio.tab = .providers } else { routeSheet = true } } label: {
                    HStack(spacing:7) { Image(systemName:studio.thread == nil ? "point.3.connected.trianglepath.dotted" : "pin"); Text(routeTitle).font(.caption.weight(.medium)).lineLimit(type.isAccessibilitySize ? nil : 2).multilineTextAlignment(.leading); Image(systemName:"chevron.down").font(.caption2); Spacer(minLength:0) }.foregroundStyle(Ink.muted).frame(minHeight:44)
                }.buttonStyle(Press()).accessibilityLabel("Provider and model, \(routeTitle)").accessibilityIdentifier("route")
                if studio.thread != nil && studio.routeProvider == nil { Text("Provider removed. Start a new conversation to use another provider.").font(.footnote).foregroundStyle(Ink.accent).padding(.bottom,6) }
                if !studio.draftImages.isEmpty {
                    let providerName = studio.thread?.route.providerName ?? studio.routeProvider?.name ?? "the selected provider"
                    Text("Photo understanding requires a vision-capable model. Sending shares photos with \(providerName).")
                        .font(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal:false,vertical:true).padding(.bottom,6)
                }
                VStack(alignment:.leading,spacing:6) {
                    if !studio.draftImages.isEmpty || importingImages {
                        ScrollView(.horizontal) {
                            HStack(spacing:8) {
                                ForEach(studio.draftImages) { attachment in
                                    ZStack(alignment:.topTrailing) {
                                        AttachmentThumbnail(attachment:attachment,size:CGSize(width:72,height:72)).clipShape(RoundedRectangle(cornerRadius:10))
                                        Button { cancelImageImport(); studio.removeDraftImage(attachment.id) } label: {
                                            Image(systemName:"xmark").font(.system(size:10,weight:.bold)).foregroundStyle(Ink.paper).frame(width:26,height:26).background(.black.opacity(0.72),in:Circle())
                                        }.buttonStyle(Press()).accessibilityLabel("Remove attached photo")
                                    }
                                }
                                if importingImages { ProgressView().frame(width:44,height:44).accessibilityLabel("Adding photos") }
                            }.padding(.horizontal,4).padding(.vertical,8)
                        }.scrollIndicators(.hidden).accessibilityLabel("Selected photos")
                    }
                    HStack(alignment:.bottom,spacing:8) {
                        Button { composing = false; choosingPhotoSource = true } label: {
                            Image(systemName:"photo").font(.body).frame(width:44,height:44).contentShape(Rectangle()).foregroundStyle(studio.draftImages.count < ImageAttachment.maxPerTurn ? Ink.accent : Ink.muted)
                        }.buttonStyle(.plain).disabled(studio.draftImages.count >= ImageAttachment.maxPerTurn || importingImages).accessibilityLabel("Add photo").accessibilityValue(String(studio.draftImages.count) + " of \(ImageAttachment.maxPerTurn) photos attached").accessibilityHint("Choose photos from Photos or Files. Photos are resized and compressed before attachment.")
                        .confirmationDialog("Add photo",isPresented:$choosingPhotoSource,titleVisibility:.visible) {
                            Button("Choose from Photos") { beginPhotoImport() }
                            Button("Choose from Files") { beginFileImport() }
                            Button("Cancel",role:.cancel) { }
                        }
                        TextField("Message…",text:$studio.draft,axis:.vertical).lineLimit(1...6).textFieldStyle(.plain).font(.body).focused($composing).accessibilityLabel("Message").accessibilityIdentifier("composer").padding(.vertical,12).padding(.leading,6)
                        if studio.busyHere {
                            Button { studio.stop(); pulse += 1 } label: { Image(systemName:"stop.fill").frame(width:44,height:44).foregroundStyle(Ink.canvas).background(Ink.accent,in:Circle()) }.buttonStyle(Press()).accessibilityLabel("Stop response").accessibilityIdentifier("stop")
                        } else {
                            Button { composing = false; follow = true; studio.send(); pulse += 1 } label: { Image(systemName:"arrow.up").font(.body.weight(.bold)).frame(width:44,height:44).foregroundStyle(studio.canSend && !importingImages ? Ink.canvas : Ink.muted).background(studio.canSend && !importingImages ? Ink.accent : Ink.raised,in:Circle()) }.buttonStyle(Press()).disabled(!studio.canSend || importingImages).accessibilityLabel("Send message").accessibilityIdentifier("send")
                        }
                    }.padding(4)
                }.panel(radius:25)
                if let id = studio.working, !studio.busyHere { Button("View active reply") { studio.open(id) }.font(.caption).frame(minHeight:44) }
            }.frame(maxWidth:640).padding(.horizontal,16).padding(.bottom,8)
        }.frame(maxWidth:.infinity).background(Ink.canvas)
    }
    private func importPhotos(_ items:[PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        guard let target = photoImportTarget else { photoItems = []; return }
        startPhotoImport(items.map(PhotoImportSource.photo),target:target)
    }
    private var importRoute: PhotoImportRoute {
        PhotoImportRoute(threadID:studio.thread?.id,providerID:studio.routeProvider?.id,model:studio.routeModel)
    }
    private func currentTarget() -> PhotoImportTarget {
        PhotoImportTarget(route:importRoute,routeRevision:routeRevision,draftRevision:draftRevision,draftText:studio.draft,draftImageIDs:studio.draftImages.map(\.id))
    }
    private func isCurrent(_ target:PhotoImportTarget,token:UUID) -> Bool {
        imageImportToken == token && target == currentTarget()
    }
    private func beginFileImport() {
        fileImportTarget = currentTarget()
        filePickerPresented = true
    }
    private func beginPhotoImport() {
        photoImportTarget = currentTarget()
        photoPickerPresented = true
    }
    private func cancelImageImport() {
        imageImportToken = nil
        imageImportTask?.cancel()
        imageImportTask = nil
        importingImages = false
        photoImportTarget = nil
        fileImportTarget = nil
        photoItems = []
        photoPickerPresented = false
        filePickerPresented = false
    }
    private func importFiles(_ result:Result<[URL],Error>) {
        guard let target = fileImportTarget else { return }
        guard target == currentTarget() else { fileImportTarget = nil; imageError = "The draft changed while the file picker was open. Please select the photos again."; return }
        switch result {
        case .success(let urls):
            guard !urls.isEmpty else { fileImportTarget = nil; return }
            startPhotoImport(urls.map(PhotoImportSource.file),target:target)
        case .failure(let error):
            fileImportTarget = nil
            if (error as? CocoaError)?.code != .userCancelled { imageError = error.localizedDescription }
        }
    }
    private func startPhotoImport(_ sources:[PhotoImportSource],target:PhotoImportTarget) {
        guard !sources.isEmpty else { return }
        guard target == currentTarget() else { photoItems = []; imageError = "The draft changed while the photo picker was open. Please select the photos again."; return }
        let available = max(0,ImageAttachment.maxPerTurn-studio.draftImages.count)
        guard available > 0 else { photoItems = []; imageError = "You can attach up to \(ImageAttachment.maxPerTurn) photos to a message."; return }
        let token = UUID()
        imageImportToken = token
        importingImages = true
        let task = Task { @MainActor in
            defer {
                if imageImportToken == token {
                    imageImportToken = nil
                    imageImportTask = nil
                    importingImages = false
                    photoImportTarget = nil
                    fileImportTarget = nil
                    photoItems = []
                }
            }
            var failures = 0
            var firstFailure: String?
            var guardedTarget = target
            for source in sources.prefix(available) {
                guard isCurrent(guardedTarget,token:token) else { break }
                do {
                    let attachment = try await source.loadAttachment()
                    guard isCurrent(guardedTarget,token:token) else { break }
                    try studio.addDraftImage(attachment)
                    guardedTarget = currentTarget()
                } catch {
                    guard isCurrent(guardedTarget,token:token) else { break }
                    failures += 1
                    if firstFailure == nil { firstFailure = error.localizedDescription }
                }
            }
            guard isCurrent(guardedTarget,token:token) else { return }
            let skipped = max(0,sources.count-available)
            if failures > 0 || skipped > 0 {
                var message = failures == 1 ? "One photo could not be added." : (failures > 1 ? String(failures) + " photos could not be added." : "")
                if let firstFailure { message += " " + firstFailure }
                if skipped > 0 { message += " The \(ImageAttachment.maxPerTurn)-photo limit was reached." }
                imageError = message
            }
        }
        imageImportTask = task
    }
    private func invalidateImageImport() {
        if let target = fileImportTarget, target != currentTarget() {
            cancelImageImport()
            filePickerPresented = false
            imageError = "The draft changed while the file picker was open. Please select the photos again."
        }
        if let target = photoImportTarget, target != currentTarget() {
            cancelImageImport()
            photoPickerPresented = false
        }
    }
}

private enum PhotoImportFailure: LocalizedError {
    case unreadable, invalidImage, tooLarge
    var errorDescription:String? {
        switch self {
        case .unreadable: return "The selected photo could not be read."
        case .invalidImage: return "The selected file is not a supported image."
        case .tooLarge: return "The photo could not be compressed below 1 MB."
        }
    }
}

private struct PhotoImportRoute: Equatable {
    let threadID:UUID?
    let providerID:UUID?
    let model:String?
}

private struct PhotoImportTarget: Equatable {
    let route:PhotoImportRoute
    let routeRevision:UUID
    let draftRevision:UUID
    let draftText:String
    let draftImageIDs:[UUID]
}

private enum PhotoImportSource {
    case photo(PhotosPickerItem)
    case file(URL)

    func loadAttachment() async throws -> ImageAttachment {
        try Task.checkCancellation()
        switch self {
        case .photo(let item):
            guard let picked = try await item.loadTransferable(type:PickedImageFile.self) else { throw PhotoImportFailure.unreadable }
            defer { try? FileManager.default.removeItem(at:picked.url.deletingLastPathComponent()) }
            let attachment = try await Task.detached(priority:.userInitiated) { try PhotoAttachmentImporter.makeAttachment(from:picked.url) }.value
            try Task.checkCancellation()
            return attachment
        case .file(let url):
            let attachment = try await Task.detached(priority:.userInitiated) {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                return try PhotoAttachmentImporter.makeAttachment(from:url)
            }.value
            try Task.checkCancellation()
            return attachment
        }
    }
}

private struct PickedImageFile: Transferable {
    let url:URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType:.image) { received in
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Permuse-Photo-" + UUID().uuidString,isDirectory:true)
            try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:false,attributes:[.protectionKey:FileProtectionType.complete])
            let copy = directory.appendingPathComponent("selected.image")
            do {
                try FileManager.default.copyItem(at:received.file,to:copy)
                try FileManager.default.setAttributes([.protectionKey:FileProtectionType.complete],ofItemAtPath:copy.path)
            } catch {
                try? FileManager.default.removeItem(at:directory)
                throw error
            }
            return PickedImageFile(url:copy)
        }
    }
}

enum PhotoAttachmentImporter {
    static func makeAttachment(from fileURL:URL) throws -> ImageAttachment {
        guard let source = CGImageSourceCreateWithURL(fileURL as CFURL,nil), CGImageSourceGetCount(source) > 0 else { throw PhotoImportFailure.invalidImage }
        for dimension in [2048,1792,1536,1280,1024,896,768,640,512,384,256] {
            let options = [kCGImageSourceCreateThumbnailFromImageAlways:true,
                          kCGImageSourceCreateThumbnailWithTransform:true,
                          kCGImageSourceThumbnailMaxPixelSize:dimension,
                          kCGImageSourceShouldCache:false] as CFDictionary
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source,0,options) else { continue }
            for quality in [0.82,0.7,0.58,0.46,0.34] {
                let output = NSMutableData()
                guard let destination = CGImageDestinationCreateWithData(output,UTType.jpeg.identifier as CFString,1,nil) else { continue }
                CGImageDestinationAddImage(destination,cgImage,[kCGImageDestinationLossyCompressionQuality:quality] as CFDictionary)
                guard CGImageDestinationFinalize(destination), output.length <= ImageAttachment.maxBytes else { continue }
                return ImageAttachment(data:output as Data,mimeType:"image/jpeg")
            }
        }
        throw PhotoImportFailure.tooLarge
    }
}

private struct AttachmentThumbnail: View {
    let attachment:ImageAttachment
    let size:CGSize
    @State private var thumbnail:UIImage?
    init(attachment:ImageAttachment,size:CGSize) {
        self.attachment = attachment
        self.size = size
    }
    var body: some View {
        Group {
            if let thumbnail { Image(uiImage:thumbnail).resizable().scaledToFill().accessibilityLabel("Attached photo") }
            else { ZStack { Ink.raised; Image(systemName:"photo").foregroundStyle(Ink.muted) } }
        }.frame(width:size.width,height:size.height).clipped()
        .task(id:attachment.id) {
            thumbnail = Self.decode(attachment.data,maxPixelSize:Int(max(size.width,size.height)*2))
        }
    }
    private static func decode(_ data:Data,maxPixelSize:Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData,nil) else { return nil }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways:true,
                      kCGImageSourceCreateThumbnailWithTransform:true,
                      kCGImageSourceThumbnailMaxPixelSize:maxPixelSize,
                      kCGImageSourceShouldCache:false] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source,0,options) else { return nil }
        return UIImage(cgImage:image)
    }
}

struct MessageRow: View {
    var entry: Entry; var model: String
    var body: some View {
        if entry.role == .user {
            HStack { Spacer(minLength:20); VStack(alignment:.leading,spacing:7) { Kicker("You"); if !entry.text.isEmpty { Text(verbatim:entry.text).font(.body).textSelection(.enabled) }; if !entry.images.isEmpty { ScrollView(.horizontal) { HStack(spacing:8) { ForEach(entry.images) { attachment in AttachmentThumbnail(attachment:attachment,size:CGSize(width:150,height:120)).clipShape(RoundedRectangle(cornerRadius:10)) } }.padding(.vertical,2) }.scrollIndicators(.hidden).accessibilityLabel("Attached photos") } }.padding(14).panel(Ink.raised,radius:17) }
        } else {
            VStack(alignment:.leading,spacing:9) {
                HStack(spacing:8) { Seal(size:23); Text(model).font(.caption.weight(.semibold)).foregroundStyle(Ink.muted).lineLimit(2) }.accessibilityElement(children:.combine).accessibilityLabel("Assistant, \(model)")
                if entry.state == .writing && entry.text.isEmpty { Waiting() }
                else if !entry.text.isEmpty {
                    if entry.state == .writing { Text(verbatim:entry.text).font(.body).lineSpacing(4).textSelection(.enabled) } else { AnswerView(text:entry.text) }
                }
                if let note = entry.note { Label(note,systemImage:entry.state == .stopped ? "stop.circle" : "exclamationmark.circle").font(.footnote).foregroundStyle(Ink.accent) }
                if !entry.text.isEmpty && entry.state != .writing { CopyControl(text:entry.text,label:"Copy reply") }
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
    }
}
struct RouteSheet: View {
    @EnvironmentObject var studio:Studio; @Environment(\.dismiss) var dismiss
    var body: some View {
        NavigationStack {
            Group {
                if let t = studio.thread {
                    ScrollView { VStack(alignment:.leading,spacing:18) { Kicker("Pinned to this thread"); Text(t.route.model).font(.title2).textSelection(.enabled); Text(studio.routeProvider?.name ?? t.route.providerName); if let p = studio.routeProvider { Text(p.base).font(.system(.footnote,design:.monospaced)).foregroundStyle(Ink.muted) }; NoteBox(icon:"pin",text:"Every message in this conversation goes to the same provider and model. Start a new conversation to change them."); Button { studio.newChat(); dismiss() } label:{ ActionLabel(title:"Start new conversation",icon:"square.and.pencil",filled:true) }.buttonStyle(Press()) }.padding(20) }
                } else { ModelList(fixed:nil) { dismiss() } }
            }.canvas().navigationTitle("Conversation route").navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement:.confirmationAction) { Button("Close") { dismiss() }.accessibilityHint("Provider changes apply to new conversations. Choose a model before sending.") } }
        }
    }
}
