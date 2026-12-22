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
    @State private var notes: PhotoNotesTarget?
    @State private var editing: Int?
    @State private var showingCaption = false
    @State private var caption = ""
    @State private var failure: String?

    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 10) {
                ForEach(Array(photos.enumerated()), id: \.offset) { index, data in
                    VStack(spacing: 0) {
                        Button { preview = ChatPhotoPreview(data: data) } label: {
                            ChatPhotoThumbnail(data: data)
                        }
                        .accessibilityLabel("Preview photo \(index + 1)")
                        .accessibilityIdentifier("draft-photo-\(index)")
                        HStack(spacing: 4) {
                            controls(index)
                            Button { update { $0.remove(index) } } label: {
                                Image(systemName: "xmark.circle").font(.body).frame(width: 44, height: 44).contentShape(Rectangle())
                            }
                            .accessibilityLabel("Remove photo \(index + 1)")
                            .accessibilityIdentifier("remove-draft-photo-\(index)")
                        }
                    }
                }
                Button {
                    do { notes = try PhotoNotesTarget(studio: studio) }
                    catch { failure = error.localizedDescription }
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: "text.viewfinder").font(.title2)
                        Text("Read locally").font(.caption.weight(.medium))
                    }.frame(minWidth: 84, minHeight: 76).contentShape(Rectangle())
                }
                .disabled(!studio.pendingPhotoImports.isEmpty)
                .accessibilityIdentifier("read-draft-photos")
                .accessibilityHint("Review text and possible subjects on this iPhone without uploading photos.")
            }.padding(.horizontal, 8)
        }
        .scrollIndicators(.hidden)
        .frame(height: 124)
        .buttonStyle(Press())
        .sheet(item: $preview) { ChatPhotoDetail(data: $0.data) }
        .sheet(item: $notes) { PhotoNotesReview(target: $0).environmentObject(studio) }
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

    private func controls(_ index: Int) -> some View {
        Menu {
            Button("Read photos locally", systemImage: "text.viewfinder") {
                do { notes = try PhotoNotesTarget(studio: studio) }
                catch { failure = error.localizedDescription }
            }.disabled(!studio.pendingPhotoImports.isEmpty)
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
            Image(systemName: "ellipsis.circle").frame(width: 44, height: 44).contentShape(Rectangle())
        }.accessibilityLabel("Edit photo \(index + 1)").accessibilityIdentifier("edit-draft-photo-\(index)")
    }

    private func reset() { showingCaption = false; editing = nil; caption = ""; preview = nil; notes = nil }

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
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(Array(ids.enumerated()), id: \.element) { index, id in
                    MessagePhoto(id: id, number: index + 1) { preview = ChatPhotoPreview(data: $0) }
                }
            }
        }
        .scrollIndicators(.hidden)
        .frame(height: 80)
        .buttonStyle(Press())
        .sheet(item: $preview) { ChatPhotoDetail(data: $0.data) }
        .onChange(of: studio.privacyEpoch) { _, _ in preview = nil }
    }
}

private struct MessagePhoto: View {
    let id: UUID
    let number: Int
    let open: (Data) -> Void
    @EnvironmentObject private var studio: Studio
    @State private var data: Data?
    @State private var failed = false

    var body: some View {
        Button { if let data { open(data) } } label: {
            if let data { ChatPhotoThumbnail(data: data) }
            else {
                Label(failed ? "Photo unavailable" : "Loading photo", systemImage: "photo")
                    .font(.caption).foregroundStyle(Ink.muted).frame(width: 100, height: 80)
            }
        }
        .disabled(data == nil)
        .accessibilityLabel("Preview attached photo \(number)")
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
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image { Image(image, scale: 1, label: Text("Attached photo")).resizable().scaledToFill() }
            else { Image(systemName: "photo").foregroundStyle(Ink.muted) }
        }
        .frame(width: 100, height: 80)
        .background(Ink.raised)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .task(id: data) {
            image = nil
            let result = await Task.detached(priority: .userInitiated) {
                try? ImageStudioMedia.raster(data, maxSide: 240)
            }.value
            if !Task.isCancelled { image = result }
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
                    Image(image, scale: 1, label: Text("Attached photo")).resizable().scaledToFit().padding()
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

#if DEBUG
@MainActor enum ChatPhotoUITestFixture {
    static func install(in studio: Studio) {
        guard CommandLine.arguments.contains("-PermuseUITest"), CommandLine.arguments.contains("-ChatPhotosFixture"),
              studio.draftPhotos.isEmpty, studio.thread == nil else { return }
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        studio.draftPhotos = [UIColor.systemRed, .systemGreen, .systemBlue, .systemYellow].compactMap { color in
            UIGraphicsImageRenderer(size: CGSize(width: 80, height: 60), format: format).image { context in
                color.setFill(); context.fill(CGRect(x: 0, y: 0, width: 80, height: 60))
            }.jpegData(compressionQuality: 0.8)
        }
    }
}
#endif
