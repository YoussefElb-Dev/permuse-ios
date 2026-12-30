import SwiftUI
import PDFKit

struct ConversationAttachment: Identifiable {
    enum Kind: Equatable { case photo(UUID), file(StoredUpload) }
    let entryID: UUID
    let turn: Int
    let offset: Int
    let kind: Kind
    var id: String { "\(entryID)-\(offset)" }

    static func collect(_ messages: [Entry]) -> [Self] {
        var attachments: [Self] = []
        for (index, entry) in messages.enumerated() {
            for (offset, photo) in entry.photoIDs.enumerated() {
                attachments.append(Self(entryID: entry.id, turn: index + 1, offset: offset, kind: .photo(photo)))
            }
            if let file = entry.upload {
                attachments.append(Self(entryID: entry.id, turn: index + 1, offset: entry.photoIDs.count, kind: .file(file)))
            }
        }
        return attachments
    }
}

/// Scope all previews and review buffers to one unlocked conversation.
struct MediaScope: Hashable {
    let owner: ObjectIdentifier
    let thread: UUID?
    let epoch: Int
    let temporary: Bool
    let protected: Bool

    @MainActor init?(_ studio: Studio) {
        guard !studio.locked, studio.library.lastThread == studio.thread?.id else { return nil }
        owner = ObjectIdentifier(studio)
        thread = studio.library.lastThread
        epoch = studio.privacyEpoch
        temporary = studio.ephemeral
        protected = studio.thread?.project.map { studio.projectPrivacy.protectedProjects.contains($0) } ?? false
    }

    @MainActor func append(_ text: String, to studio: Studio) throws {
        guard MediaScope(studio) == self, studio.working == nil, !studio.preparingBrief else {
            throw LocalFailure("Reopen the current draft before adding text.")
        }
        try studio.appendDeviceText(text)
    }
}

/// Navigation destinations may outlive their parent list on a navigation stack.
@MainActor struct MediaReviewGuard: ViewModifier {
    let scope: MediaScope
    @EnvironmentObject private var studio: Studio
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @State private var invalidated = false

    func body(content: Content) -> some View {
        Group {
            if invalidated || MediaScope(studio) != scope || phase == .background {
                Color.black.onAppear { invalidated = true; dismiss() }
            } else { content }
        }.privacySensitive().accessibilityHidden(phase != .active)
            .overlay { if phase != .active { Color.black.ignoresSafeArea() } }
    }
}

@MainActor struct MediaLab: View {
    @EnvironmentObject private var studio: Studio
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if phase == .background { Color.black }
            else if let scope = MediaScope(studio) {
                MediaLabContent(scope: scope).id(scope)
            } else { ContentUnavailableView("Unlock this conversation", systemImage: "lock") }
        }
        .navigationTitle("Media lab").navigationBarTitleDisplayMode(.inline)
        .privacySensitive().accessibilityHidden(phase != .active)
        .overlay { if phase != .active { Color.black.ignoresSafeArea() } }
    }
}

@MainActor private struct MediaLabContent: View {
    let scope: MediaScope
    @EnvironmentObject private var studio: Studio
    @State private var selection: ConversationAttachment?

    var body: some View {
        let attachments = ConversationAttachment.collect(studio.thread?.messages ?? [])
        List {
            Section("On this iPhone") {
                NavigationLink { MediaAudioReview(scope: scope) } label: { Label("Audio to summary draft", systemImage: "waveform") }
                NavigationLink { MediaTableEditor(scope: scope) } label: { Label("Table to CSV", systemImage: "tablecells") }
            }
            Section("Conversation attachments · \(attachments.count)") {
                if attachments.isEmpty {
                    Text("Photos and files from messages in this chat appear here.").foregroundStyle(.secondary)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 12)], spacing: 16) {
                        ForEach(attachments) { item in
                            Button { selection = item } label: { AttachmentTile(item: item) }
                                .buttonStyle(.plain)
                        }
                    }.padding(.vertical, 8)
                }
            }
        }.folioForm()
        .sheet(item: $selection) { item in
            if MediaScope(studio) == scope, attachments.contains(where: { $0.id == item.id && $0.kind == item.kind }) {
                AttachmentPreview(item: item).modifier(MediaReviewGuard(scope: scope))
            }
        }
    }
}

private struct AttachmentTile: View {
    let item: ConversationAttachment
    @EnvironmentObject private var studio: Studio
    @State private var data: Data?

    var body: some View {
        VStack {
            switch item.kind {
            case .photo(let id):
                Group {
                    if let data { ChatPhotoThumbnail(data: data) }
                    else { Image(systemName: "photo").frame(width: 100, height: 80) }
                }.task(id: id) { data = try? studio.photoData(id) }
                Text("Photo \(item.offset + 1)")
            case .file(let file):
                Image(systemName: "doc.text").font(.title).frame(width: 100, height: 80)
                    .background(Ink.raised, in: RoundedRectangle(cornerRadius: 12))
                Text(verbatim: file.name).lineLimit(1).truncationMode(.middle)
            }
            Text("Message \(item.turn)").foregroundStyle(.secondary)
        }.font(.caption)
    }
}

@MainActor struct AttachmentPreview: View {
    let item: ConversationAttachment
    @EnvironmentObject private var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var data: Data?
    @State private var failed = false

    var body: some View {
        Group {
            if let data {
                switch item.kind {
                case .photo: ChatPhotoDetail(data: data)
                case .file(let file) where UploadContent.imageType(file.mime) != nil || UploadContent.looksLikeRasterImage(mime: file.mime, filename: file.name):
                    ChatPhotoDetail(data: data)
                case .file(let file):
                    NavigationStack {
                        Group {
                            if file.mime == "application/pdf", let pdf = PDFDocument(data: data), !pdf.isLocked {
                                AttachmentPDF(document: pdf)
                            } else if let text = String(data: data, encoding: .utf8) {
                                ScrollView { Text(verbatim: String(text.prefix(100_000))).padding() }
                            } else { ContentUnavailableView("Preview unavailable", systemImage: "doc", description: Text(file.mime)) }
                        }.navigationTitle(file.name).navigationBarTitleDisplayMode(.inline)
                        .toolbar { Button("Done") { dismiss() } }
                    }
                }
            } else if failed { ContentUnavailableView("Attachment unavailable", systemImage: "doc") }
            else { ProgressView() }
        }.privacySensitive().overlay { if phase != .active { Color.black.ignoresSafeArea() } }
        .onChange(of: studio.library.lastThread) { _, _ in data = nil; dismiss() }
        .onChange(of: studio.privacyEpoch) { _, _ in data = nil; dismiss() }
        .onChange(of: phase) { _, next in if next == .background { data = nil; dismiss() } }
        .task {
            do {
                guard let scope = MediaScope(studio), let entry = studio.thread?.messages.first(where: { $0.id == item.entryID }) else {
                    throw LocalFailure("Attachment unavailable.")
                }
                switch item.kind {
                case .photo(let id): data = try studio.photoData(id)
                case .file(let file):
                    guard !studio.ephemeral, entry.upload == file else { throw LocalFailure("Attachment unavailable.") }
                    let url = studio.disk.uploadURL(file.id)
                    let bytes = try await Self.read(url)
                    try Task.checkCancellation()
                    guard MediaScope(studio) == scope, studio.thread?.messages.contains(where: { $0.id == entry.id && $0.upload == file }) == true else {
                        throw LocalFailure("Attachment unavailable.")
                    }
                    data = bytes
                }
            } catch { failed = true }
        }
    }

    private nonisolated static func read(_ url: URL) async throws -> Data {
        try ImageStudioMedia.read(url, limit: 12_000_000)
    }
}

private struct AttachmentPDF: UIViewRepresentable {
    let document: PDFDocument
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView(); view.document = document; view.autoScales = true; return view
    }
    func updateUIView(_ view: PDFView, context: Context) {}
}
