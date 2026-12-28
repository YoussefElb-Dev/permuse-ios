import SwiftUI
import ImageIO
import UIKit

private struct ChatPhotoPreview: Identifiable {
    let id = UUID()
    let data: Data
}

@MainActor private struct PhotoRemoval {
    let id = UUID()
    let expires = Date().addingTimeInterval(5)
    let remaining: ChatPhotoImportTarget
    let remainingText: String
    let original: [Data]
    let text: String

    func matches(_ studio: Studio) -> Bool {
        Date() < expires && studio.draft == remainingText && (try? ChatPhotoImportTarget(studio: studio)) == remaining
    }
}

struct DraftPhotoStrip: View {
    @EnvironmentObject private var studio: Studio
    @Environment(\.scenePhase) private var phase
    @Binding var photos: [Data]
    @State private var preview: ChatPhotoPreview?
    @AppMotion private var motion
    @State private var notes: PhotoNotesTarget?
    @State private var managing = false
    @State private var removal: PhotoRemoval?
    @State private var failure: String?

    var body: some View {
        if !photos.isEmpty || removal != nil { strip }
    }

    private var strip: some View {
        VStack(spacing: 0) {
            if !photos.isEmpty {
                toolbar
                thumbnails
            }
            if let removal, removal.matches(studio) {
                HStack {
                    Text("Photo removed").font(.footnote).foregroundStyle(Ink.muted)
                    Spacer(minLength: Space.sm)
                    Button("Undo") { undo(removal) }
                        .frame(minWidth: 56, minHeight: 44).accessibilityIdentifier("undo-photo-removal")
                }.font(.subheadline.weight(.semibold))
            }
        }
        .buttonStyle(Press())
        .task(id: removal?.id) {
            guard let pending = removal else { return }
            do { try await Task.sleep(for: .seconds(max(0, pending.expires.timeIntervalSinceNow))) } catch { return }
            if pending.id == removal?.id { removal = nil }
        }
        .sheet(item: $preview) { ChatPhotoDetail(data: $0.data) }
        .sheet(item: $notes) { PhotoNotesReview(target: $0).environmentObject(studio) }
        .sheet(isPresented: $managing) { DraftPhotoManager().environmentObject(studio) }
        .alert("Photo changes", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK") { failure = nil }
        } message: { Text(failure ?? "") }
        .onChange(of: photos) { _, _ in
            preview = nil; notes = nil
            invalidateUndo()
        }
        .onChange(of: studio.composerText) { _, _ in invalidateUndo() }
        .onChange(of: studio.draftSession) { _, _ in invalidateUndo() }
        .onChange(of: studio.routeProvider?.id) { _, _ in reset() }
        .onChange(of: studio.routeModel) { _, _ in reset() }
        .onChange(of: studio.uploadDraft) { _, _ in invalidateUndo() }
        .onChange(of: studio.pendingPhotoImports) { _, pending in if !pending.isEmpty { removal = nil } }
        .onChange(of: studio.library.lastThread) { _, _ in reset() }
        .onChange(of: studio.privacyEpoch) { _, _ in reset() }
        .onChange(of: studio.tab) { _, _ in reset() }
        .onChange(of: phase) { _, next in if next == .background { reset() } }
        .onDisappear { removal = nil }
    }

    private var toolbar: some View {
        HStack(spacing: Space.sm) {
            Button { removal = nil; managing = true } label: {
                ViewThatFits(in: .horizontal) {
                    Text("Manage photos (\(photos.count))").fixedSize()
                    Text("Manage (\(photos.count))").fixedSize()
                    Label("\(photos.count)", systemImage: "photo.stack")
                }.frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("Manage photos").accessibilityValue("\(photos.count) attached")
            .accessibilityIdentifier("manage-draft-photos")
            Spacer(minLength: 0)
            Button(action: readPhotos) {
                ViewThatFits(in: .horizontal) {
                    Label("Read on iPhone", systemImage: "text.viewfinder").fixedSize()
                    Image(systemName: "text.viewfinder")
                }.frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("Read on iPhone")
            .accessibilityIdentifier("read-draft-photos")
            .accessibilityHint("Review text and possible subjects on this iPhone without uploading photos.")
        }
        .font(.footnote.weight(.semibold)).foregroundStyle(Ink.accent)
        .disabled(!studio.pendingPhotoImports.isEmpty)
    }

    private var thumbnails: some View {
        GeometryReader { frame in
            let count = CGFloat(max(1, photos.count))
            let available = frame.size.width - Space.sm * (count - 1)
            let tile = min(104, max(60, floor(available / count)))
            ScrollView(.horizontal) {
                HStack(spacing: Space.sm) {
                    ForEach(Array(photos.enumerated()), id: \.offset) { index, data in
                        photoTile(data, at: index, width: tile).transition(motion.attachment)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        }
        .frame(height: 92)
        .animation(motion.arrival, value: photos.count)
    }

    private func photoTile(_ data: Data, at index: Int, width: CGFloat) -> some View {
        ZStack {
            Button { preview = ChatPhotoPreview(data: data) } label: {
                ChatPhotoThumbnail(data: data, width: width, height: 92)
            }
            .accessibilityLabel("Preview photo \(index + 1)")
            .accessibilityIdentifier("draft-photo-\(index)")
            .accessibilityAction(named: "Read on iPhone") { readPhotos() }

            Button { remove(index, expected: data) } label: { badge("xmark", alignment: .topTrailing) }
                .accessibilityLabel("Remove photo \(index + 1)")
                .accessibilityIdentifier("remove-draft-photo-\(index)")
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .disabled(!studio.pendingPhotoImports.isEmpty)
        }
        .frame(width: width, height: 92)
    }

    private func readPhotos() {
        do { removal = nil; notes = try PhotoNotesTarget(studio: studio) }
        catch { failure = error.localizedDescription }
    }

    private func badge(_ icon: String, alignment: Alignment) -> some View {
        Image(systemName: icon).font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
            .frame(width: 25, height: 25).background(.black.opacity(0.72), in: Circle())
            .overlay { Circle().strokeBorder(.white.opacity(0.24), lineWidth: 0.7) }
            .padding(5).frame(width: 44, height: 44, alignment: alignment)
            .contentShape(Rectangle())
    }

    private func invalidateUndo() {
        if let removal, !removal.matches(studio) { self.removal = nil }
    }

    private func reset() { preview = nil; notes = nil; managing = false; removal = nil; failure = nil }

    private func remove(_ index: Int, expected: Data) {
        guard !studio.locked, studio.library.lastThread == studio.thread?.id, phase == .active,
              studio.pendingPhotoImports.isEmpty, photos.indices.contains(index), photos[index] == expected else { return }
        let original = photos, text = studio.draft
        var draft = DraftPhotoLayout(original, text: text)
        draft.remove(index)
        do {
            let rendered = try draft.rendered()
            studio.shieldApproval = nil
            if text != rendered { studio.draft = rendered }
            photos = draft.photos
            removal = PhotoRemoval(remaining: try ChatPhotoImportTarget(studio: studio), remainingText: rendered,
                                   original: original, text: text)
        } catch { failure = error.localizedDescription }
    }

    private func undo(_ change: PhotoRemoval) {
        guard change.id == removal?.id, change.matches(studio),
              studio.pendingPhotoImports.isEmpty, phase == .active, studio.availablePhotoSlots > 0 else { return }
        removal = nil
        studio.shieldApproval = nil
        if studio.draft != change.text { studio.draft = change.text }
        photos = change.original
    }
}

private struct DraftPhotoManager: View {
    @EnvironmentObject private var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var target: ChatPhotoImportTarget?
    @State private var markup: PhotoMarkupTarget?
    @State private var editing: Int?
    @State private var showingCaption = false
    @State private var caption = ""
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            List {
                let items = DraftPhotoLayout(studio.draftPhotos, text: studio.draft).items
                ForEach(items.indices, id: \.self) { index in
                    let item = items[index]
                    Section {
                        HStack(spacing: Space.md) {
                            ChatPhotoThumbnail(data: item.data, width: 72, height: 72)
                            VStack(alignment: .leading, spacing: Space.xs) {
                                Text("Photo \(index + 1)").font(.headline)
                                Text(item.caption.isEmpty ? "No caption" : item.caption)
                                    .font(.subheadline).foregroundStyle(Ink.muted).lineLimit(3)
                            }
                            Spacer(minLength: 0)
                            controls(index)
                        }
                        Button("Mark up photo", systemImage: "pencil.tip.crop.circle") {
                            guard valid else { return }
                            do { markup = try PhotoMarkupTarget(studio: studio, index: index) }
                            catch { failure = error.localizedDescription }
                        }.accessibilityIdentifier("markup-photo-\(index)")
                        Button("Photo caption", systemImage: "text.bubble") {
                            caption = item.caption; editing = index; showingCaption = true
                        }.accessibilityIdentifier("caption-photo-\(index)")
                    }.listRowBackground(Ink.surface)
                }
            }
            .disabled(!studio.pendingPhotoImports.isEmpty)
            .folioForm().privacySensitive().navigationTitle("Manage photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("done-managing-photos")
                }
            }
            .onAppear { if target == nil { target = try? ChatPhotoImportTarget(studio: studio) } }
            .fullScreenCover(item: $markup, onDismiss: { if !valid { dismiss() } }) {
                PhotoMarkupEditor(target: $0).environmentObject(studio)
            }
            .alert("Photo caption", isPresented: $showingCaption) {
                TextField("Caption", text: $caption)
                Button("Save") {
                    if let editing, studio.draftPhotos.indices.contains(editing) {
                        update { $0.items[editing].caption = caption }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Captions appear at the end of your message. Leave blank to remove.") }
            .alert("Photo changes", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("OK") { failure = nil }
            } message: { Text(failure ?? "") }
        }
    }

    private var valid: Bool {
        guard let target, phase == .active, studio.pendingPhotoImports.isEmpty else { return false }
        return (try? ChatPhotoImportTarget(studio: studio)) == target
    }

    private func controls(_ index: Int) -> some View {
        Menu {
            Button("Move earlier", systemImage: "arrow.up") { update { $0.move(index, by: -1) } }
                .disabled(index == 0)
            Button("Move later", systemImage: "arrow.down") { update { $0.move(index, by: 1) } }
                .disabled(index >= studio.draftPhotos.count - 1)
        } label: {
            Image(systemName: "arrow.up.arrow.down").frame(width: 44, height: 44)
        }
        .accessibilityLabel("Move photo \(index + 1)")
        .accessibilityIdentifier("edit-draft-photo-\(index)")
        .disabled(studio.draftPhotos.count == 1)
    }

    private func update(_ change: (inout DraftPhotoLayout) -> Void) {
        guard valid else { dismiss(); return }
        var draft = DraftPhotoLayout(studio.draftPhotos, text: studio.draft)
        change(&draft)
        do {
            let rendered = try draft.rendered()
            studio.shieldApproval = nil
            if studio.draft != rendered { studio.draft = rendered }
            if studio.draftPhotos != draft.photos { studio.draftPhotos = draft.photos }
            target = try ChatPhotoImportTarget(studio: studio)
        } catch { failure = error.localizedDescription }
    }
}

struct MessagePhotoStrip: View {
    let ids: [UUID]
    @EnvironmentObject private var studio: Studio
    @State private var preview: ChatPhotoPreview?

    var body: some View {
        let columns = ids.count == 1 ? 1 : 2
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.sm), count: columns), spacing: Space.sm) {
            ForEach(Array(ids.enumerated()), id: \.element) { index, id in
                MessagePhoto(id: id, number: index + 1, single: ids.count == 1) { preview = ChatPhotoPreview(data: $0) }
            }
        }
        .frame(maxWidth: ids.count == 1 ? 228 : 276)
        .buttonStyle(Press())
        .sheet(item: $preview) { ChatPhotoDetail(data: $0.data) }
        .onChange(of: studio.privacyEpoch) { _, _ in preview = nil }
    }
}

private struct MessagePhoto: View {
    let id: UUID
    let number: Int
    let single: Bool
    let open: (Data) -> Void
    @EnvironmentObject private var studio: Studio
    @State private var data: Data?
    @State private var failed = false

    var body: some View {
        Button { if let data { open(data) } } label: {
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(Ink.surface)
                .aspectRatio(single ? 1.4 : 1.24, contentMode: .fit)
                .overlay {
                    if let data { ChatPhotoThumbnail(data: data, width: nil, height: nil) }
                    else if failed {
                        Label("Photo unavailable", systemImage: "exclamationmark.circle")
                            .font(.caption).foregroundStyle(Ink.warning).padding(Space.sm)
                    } else {
                        LoadingPlaceholder(radius: Space.md)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        }
        .disabled(data == nil)
        .accessibilityLabel(failed ? "Photo \(number) unavailable" : (data == nil ? "Loading photo \(number)" : "Preview attached photo \(number)"))
        .accessibilityIdentifier("message-photo-\(id.uuidString)")
        .task(id: studio.privacyEpoch) {
            data = nil; failed = false
            do {
                try Task.checkCancellation()
                data = try studio.photoData(id)
            } catch { if !Task.isCancelled { failed = true } }
        }
    }
}

struct ChatPhotoThumbnail: View {
    let data: Data
    var width: CGFloat? = 100
    var height: CGFloat? = 80
    @State private var image: CGImage?
    @State private var decodeFailed = false

    var body: some View {
        Group {
            if let image { Image(image, scale: 1, label: Text("Attached photo")).resizable().scaledToFill() }
            else if decodeFailed {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(Ink.warning)
                    .accessibilityLabel("Photo unavailable")
            }
            else { LoadingPlaceholder(radius: Space.md) }
        }
        .frame(width: width, height: height)
        .background(Ink.raised)
        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        .task(id: data) {
            image = nil; decodeFailed = false
            let edge = width == nil ? 720 : 320
            let result = await Task.detached(priority: .userInitiated) {
                try? ImageStudioMedia.raster(data, maxSide: edge)
            }.value
            if !Task.isCancelled { image = result; decodeFailed = result == nil }
        }
    }
}

struct ChatPhotoDetail: View {
    let data: Data
    @Environment(\.dismiss) private var dismiss
    @State private var image: CGImage?
    @State private var loading = true

    var body: some View {
        NavigationStack {
            Group {
                if let image {
                    ZoomPhoto(image: image).padding(.horizontal, 6)
                } else if loading { ProgressView("Loading photo…") }
                else { ContentUnavailableView("Photo unavailable", systemImage: "photo") }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).canvas()
            .navigationTitle("Photo preview").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .task(id: data) {
            let result = await Task.detached(priority: .userInitiated) {
                try? ImageStudioMedia.raster(data, maxSide: ImagePrompt.maxSide)
            }.value
            if !Task.isCancelled { image = result; loading = false }
        }
    }
}

/// Use the native scroll view for pinch, double tap, panning, and edge damping.
/// The image's actual contents stay aspect-fit even after rotating the phone.
private struct ZoomPhoto: UIViewRepresentable {
    let image: CGImage

    final class Coordinator: NSObject, UIScrollViewDelegate {
        let picture = UIImageView()
        var size = CGSize.zero
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }

        @objc func doubleTap(_ recognizer: UITapGestureRecognizer) {
            guard let scroll = recognizer.view as? UIScrollView else { return }
            if scroll.zoomScale > 1.01 { scroll.setZoomScale(1, animated: true); return }
            let center = recognizer.location(in: picture)
            let size = CGSize(width: scroll.bounds.width / 2.5, height: scroll.bounds.height / 2.5)
            scroll.zoom(to: CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                                   width: size.width, height: size.height), animated: true)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> UIScrollView {
        let view = UIScrollView()
        view.delegate = context.coordinator
        view.minimumZoomScale = 1
        view.maximumZoomScale = 6
        view.showsHorizontalScrollIndicator = false
        view.showsVerticalScrollIndicator = false
        view.contentInsetAdjustmentBehavior = .never
        let picture = context.coordinator.picture
        picture.image = UIImage(cgImage: image)
        picture.contentMode = .scaleAspectFit
        picture.isAccessibilityElement = true
        picture.accessibilityLabel = "Attached photo"
        picture.accessibilityTraits = .image
        picture.frame = view.bounds
        picture.autoresizingMask = [.flexibleHeight, .flexibleWidth]
        view.addSubview(picture)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTap(_:)))
        tap.numberOfTapsRequired = 2
        view.addGestureRecognizer(tap)
        return view
    }
    func updateUIView(_ view: UIScrollView, context: Context) {
        if context.coordinator.size != view.bounds.size {
            context.coordinator.size = view.bounds.size
            view.setZoomScale(1, animated: false)
            context.coordinator.picture.frame = view.bounds
            view.contentSize = view.bounds.size
        }
    }
}

#if DEBUG
@MainActor enum ChatPhotoUITestFixture {
    static func install(in studio: Studio) {
        guard CommandLine.arguments.contains("-PermuseUITest"), CommandLine.arguments.contains("-ChatPhotosFixture"),
              studio.draftPhotos.isEmpty, studio.thread == nil else { return }
        if studio.ephemeral && CommandLine.arguments.contains("-EmptyTemporaryDraft") { return }
        studio.draftPhotos = samples
    }

    // Cache synthetic JPEGs once. Entering a sheet never synchronously redraws
    // four UIImages while the presenting view is being laid out.
    private static let samples: [Data] = {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        return [UIColor.systemRed, .systemGreen, .systemBlue, .systemYellow].compactMap { color in
            UIGraphicsImageRenderer(size: CGSize(width: 80, height: 60), format: format).image { context in
                color.setFill(); context.fill(CGRect(x: 0, y: 0, width: 80, height: 60))
            }.jpegData(compressionQuality: 0.8)
        }
    }()
}
#endif

/// Decode only a thumbnail until a reviewer explicitly opens a photo.
struct RequestPhotoRow: View {
    let data: Data
    let name: String
    var original = false
    var compact = false
    @State private var inspecting = false
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        Button { inspecting = true } label: {
            let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                                 : AnyLayout(HStackLayout(spacing: 12))
            layout {
                ChatPhotoThumbnail(data: data, width: compact ? 48 : 68, height: compact ? 48 : 68)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: name).font(.body.weight(.medium)).foregroundStyle(Ink.paper)
                    if !compact {
                        Text((original ? "Original · " : "JPEG · ") + ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))
                            .font(.footnote).foregroundStyle(Ink.muted)
                    } else if original {
                        Text("Original file").font(.footnote).foregroundStyle(Ink.warning)
                    }
                }
                if !type.isAccessibilitySize {
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.footnote).foregroundStyle(Ink.muted)
                }
            }.multilineTextAlignment(.leading)
        }
        .buttonStyle(Press()).accessibilityHint("Preview at full size")
        .sheet(isPresented: $inspecting) { ChatPhotoDetail(data: data) }
    }
}
