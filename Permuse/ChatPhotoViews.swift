import SwiftUI
import ImageIO
import UIKit

private struct ChatPhotoPreview: Identifiable {
    let id = UUID()
    let data: Data
}

struct DraftPhotoStrip: View {
    @Binding var photos: [Data]
    @State private var preview: ChatPhotoPreview?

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
                        Button { if photos.indices.contains(index) { photos.remove(at: index) } } label: {
                            Image(systemName: "xmark.circle").font(.body).frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel("Remove photo \(index + 1)")
                        .accessibilityIdentifier("remove-draft-photo-\(index)")
                    }
                }
            }.padding(.horizontal, 8)
        }
        .scrollIndicators(.hidden)
        .frame(height: 124)
        .buttonStyle(Press())
        .sheet(item: $preview) { ChatPhotoDetail(data: $0.data) }
        .onChange(of: photos) { _, _ in preview = nil }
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

private struct ChatPhotoThumbnail: View {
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

private struct ChatPhotoDetail: View {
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
