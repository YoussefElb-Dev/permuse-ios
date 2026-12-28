import SwiftUI
import ImageIO
import UIKit

private struct ChatPhotoPreview: Identifiable {
    let id = UUID()
    let data: Data
}

struct DraftPhotoStrip: View {
    @EnvironmentObject private var studio: Studio
    @Environment(\.scenePhase) private var phase
    @Binding var photos: [Data]
    @State private var preview: ChatPhotoPreview?
    @AppMotion private var motion
    @State private var notes: PhotoNotesTarget?
    @State private var markup: PhotoMarkupTarget?
    @State private var editing: Int?
    @State private var showingCaption = false
    @State private var caption = ""
    @State private var failure: String?

    var body: some View {
        GeometryReader { frame in
            let count = CGFloat(max(1, photos.count))
            let gap = Space.sm
            let available = frame.size.width - 4 - gap * (count - 1)
            // Keep every thumbnail visible when the phone is wide enough.
            // The photo menu always offers local reading on narrower screens.
            let showReader = available >= count * 72 + 104
            let tile = min(102, max(62, floor((available - (showReader ? 104 : 0)) / count)))
            ScrollView(.horizontal) {
                HStack(spacing: gap) {
                    ForEach(Array(photos.enumerated()), id: \.offset) { index, data in
                        photoTile(data, at: index, width: tile).transition(motion.attachment)
                    }
                    if showReader { readButton }
                }.padding(.horizontal, 2)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        }
        .frame(height: 92)
        .animation(motion.arrival, value: photos.count)
        .buttonStyle(Press())
        .sheet(item: $preview) { ChatPhotoDetail(data: $0.data) }
        .sheet(item: $notes) { PhotoNotesReview(target: $0).environmentObject(studio) }
        .fullScreenCover(item: $markup) { PhotoMarkupEditor(target: $0).environmentObject(studio) }
        .alert("Photo caption", isPresented: $showingCaption) {
            TextField("Caption", text: $caption)
            Button("Save") {
                if let editing, photos.indices.contains(editing) { update { $0.items[editing].caption = caption } }
                reset()
            }
            Button("Cancel", role: .cancel) { reset() }
        } message: { Text("Captions appear at the end of your message. Leave blank to remove.") }
        .alert("Photo changes", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK") { failure = nil }
        } message: { Text(failure ?? "") }
        .onChange(of: photos) { _, _ in reset() }
        .onChange(of: studio.library.lastThread) { _, _ in reset() }
        .onChange(of: studio.privacyEpoch) { _, _ in reset() }
        .onChange(of: phase) { _, next in if next == .background { reset() } }
    }

    private func photoTile(_ data: Data, at index: Int, width: CGFloat) -> some View {
        ZStack {
            Button { preview = ChatPhotoPreview(data: data) } label: {
                ChatPhotoThumbnail(data: data, width: width, height: 92)
            }
            .accessibilityLabel("Preview photo \(index + 1)")
            .accessibilityIdentifier("draft-photo-\(index)")
            .accessibilityAction(named: "Read photos locally") { readPhotos() }

            Button { update { $0.remove(index) } } label: { badge("xmark", alignment: .topTrailing) }
                .accessibilityLabel("Remove photo \(index + 1)")
                .accessibilityIdentifier("remove-draft-photo-\(index)")
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            controls(index)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }
        // Leave the center outside both 44-point controls even with four photos.
        .frame(width: width, height: 92)
    }

    private var readButton: some View {
        Button(action: readPhotos) {
            VStack(spacing: 6) {
                Image(systemName: "text.viewfinder").font(.system(size: 20))
                Text("Read locally").font(.caption.weight(.medium)).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .multilineTextAlignment(.center)
            }.frame(width: 96, height: 92).panel(radius: 16)
        }
        .disabled(!studio.pendingPhotoImports.isEmpty)
        .accessibilityIdentifier("read-draft-photos")
        .accessibilityHint("Review text and possible subjects on this iPhone without uploading photos.")
    }

    private func readPhotos() {
        do { notes = try PhotoNotesTarget(studio: studio) }
        catch { failure = error.localizedDescription }
    }

    private func badge(_ icon: String, alignment: Alignment) -> some View {
        Image(systemName: icon).font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
            .frame(width: 25, height: 25).background(.black.opacity(0.72), in: Circle())
            .overlay { Circle().strokeBorder(.white.opacity(0.24), lineWidth: 0.7) }
            .padding(5).frame(width: 44, height: 44, alignment: alignment)
            .contentShape(Rectangle())
    }

    private func controls(_ index: Int) -> some View {
        Menu {
            Button("Mark up photo", systemImage: "pencil.tip.crop.circle") {
                do { markup = try PhotoMarkupTarget(studio: studio, index: index) }
                catch { failure = error.localizedDescription }
            }
            .disabled(!studio.pendingPhotoImports.isEmpty)
            .accessibilityIdentifier("markup-photo-\(index)")
            Button("Read photos locally", systemImage: "text.viewfinder", action: readPhotos)
                .disabled(!studio.pendingPhotoImports.isEmpty)
            Button("Photo caption", systemImage: "text.bubble") {
                guard photos.indices.contains(index) else { return }
                caption = DraftPhotoLayout(photos, text: studio.draft).items[index].caption
                editing = index; showingCaption = true
            }
            Button("Move earlier", systemImage: "arrow.left") { update { $0.move(index, by: -1) } }
                .disabled(index == 0)
            Button("Move later", systemImage: "arrow.right") { update { $0.move(index, by: 1) } }
                .disabled(index >= photos.count - 1)
        } label: {
            badge("ellipsis", alignment: .bottomLeading)
        }.accessibilityLabel("Edit photo \(index + 1)").accessibilityIdentifier("edit-draft-photo-\(index)")
    }

    private func reset() { showingCaption = false; editing = nil; caption = ""; preview = nil; notes = nil; markup = nil }

    private func update(_ change: (inout DraftPhotoLayout) -> Void) {
        guard !studio.locked, studio.library.lastThread == studio.thread?.id, phase == .active else { return }
        var draft = DraftPhotoLayout(photos, text: studio.draft)
        change(&draft)
        do {
            let rendered = try draft.rendered()
            if studio.draft != rendered { studio.draft = rendered }
            photos = draft.photos
        }
        catch { failure = error.localizedDescription }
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
    @State private var inspecting = false
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        Button { inspecting = true } label: {
            let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                                 : AnyLayout(HStackLayout(spacing: 12))
            layout {
                ChatPhotoThumbnail(data: data, width: 68, height: 68)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: name).font(.body.weight(.medium)).foregroundStyle(Ink.paper)
                    Text((original ? "Original · " : "JPEG · ") + ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))
                        .font(.footnote).foregroundStyle(Ink.muted)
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
