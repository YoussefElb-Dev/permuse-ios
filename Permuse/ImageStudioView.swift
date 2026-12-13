import PhotosUI
import SwiftUI

@MainActor struct ImageStudioView: View {
    @EnvironmentObject private var studio: Studio
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if phase == .background { Color.black }
            else if studio.locked || studio.ephemeral {
                ContentUnavailableView("Images unavailable", systemImage: "lock", description: Text("Open your unlocked local library to use Images."))
            } else { ImageStudioWorkspace(studio: studio).id(studio.disk.folder) }
        }
        .privacySensitive().accessibilityHidden(phase != .active)
        .overlay { if phase != .active { Color.black.ignoresSafeArea() } }
    }
}

private enum ImageStudioInput: Equatable { case photo(PhotosPickerItem), gallery(UUID) }

@MainActor private struct ImageStudioWorkspace: View {
    @ObservedObject var studio: Studio
    @StateObject private var session = ImageStudioSession()
    @AppStorage("images.provider") private var providerID = ""
    @AppStorage("images.model") private var model = "gpt-image-1"
    @State private var prompt = ""
    @State private var aspect: ImageStudioAspect = .automatic
    @State private var quality: ImageStudioQuality = .automatic
    @State private var editing = false
    @State private var source: ImageStudioInput?
    @State private var editPNG: Data?
    @State private var editPreview: CGImage?
    @State private var pickingError: String?
    @FocusState private var typing: Bool

    private var gallery: ImageStudioGallery { ImageStudioGallery(libraryFolder: studio.disk.folder) }
    private var provider: Provider? { studio.provider(UUID(uuidString: providerID)) }
    private var recipe: ImageStudioRecipe {
        ImageStudioRecipe(model: model.trimmingCharacters(in: .whitespacesAndNewlines),
                          prompt: prompt.trimmingCharacters(in: .whitespacesAndNewlines), aspect: aspect, quality: quality)
    }
    private var valid: Bool { (try? recipe.validate()) != nil && provider != nil && (!editing || editPNG != nil) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Action", selection: $editing) { Text("Generate").tag(false); Text("Edit").tag(true) }
                        .pickerStyle(.segmented)
                    if editing { editInput }
                    TextField(editing ? "Describe what to change…" : "Describe the image you want…", text: $prompt, axis: .vertical)
                        .lineLimit(3...8).focused($typing).accessibilityLabel("Image prompt").accessibilityIdentifier("image-prompt")
                } header: { Text("Canvas") }
                .disabled(session.busy)
                Section {
                    Picker("Provider", selection: $providerID) {
                        Text("Choose provider").tag("")
                        ForEach(studio.library.providers) { Text($0.name).tag($0.id.uuidString) }
                    }
                    TextField("Exact image model ID", text: $model).textInputAutocapitalization(.never)
                        .autocorrectionDisabled().focused($typing).accessibilityIdentifier("image-model")
                    Picker("Aspect", selection: $aspect) {
                        ForEach(ImageStudioAspect.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Quality", selection: $quality) {
                        ForEach(ImageStudioQuality.allCases, id: \.self) { level in
                            Text(level == .automatic ? "Provider default" : level.rawValue.uppercased()).tag(level)
                        }
                    }
                } header: { Text("Image settings") } footer: {
                    Text(studio.library.providers.isEmpty ? "Add a provider in Providers to get started." : "Only the selected provider receives your prompt and edit image. Image models and supported settings vary by provider.")
                }.disabled(session.busy)
                Section {
                    if session.busy {
                        HStack { ProgressView(); Text(session.status); Spacer(); Button("Cancel") { session.cancel() } }
                    } else {
                        Button {
                            guard let provider, valid else { return }
                            typing = false
                            session.start(studio: studio, providerID: provider.id, recipe: recipe, editPNG: editing ? editPNG : nil, gallery: gallery)
                        } label: {
                            ActionLabel(title: editing ? "Edit image" : "Generate image", icon: "sparkles", filled: true)
                        }.buttonStyle(.plain).disabled(!valid || !session.ready).accessibilityIdentifier("image-submit")
                        if !session.status.isEmpty { Text(session.status).font(.footnote) }
                    }
                    if let error = session.error {
                        Text(error).font(.footnote).foregroundStyle(Ink.accent)
                        if !session.ready { Button("Retry gallery") { Task { await session.reload(gallery) } } }
                    }
                }
                Section {
                    if session.items.isEmpty { Text(session.ready ? "Your finished images will appear here." : "Loading gallery…").foregroundStyle(.secondary) }
                    ForEach(session.items) { item in
                        NavigationLink {
                            ImageStudioDetail(item: item, gallery: gallery, session: session) { edit in reuse(item, forEdit: edit) }
                        } label: {
                            HStack(spacing: 12) {
                                ImageStudioPicture(item: item, gallery: gallery, thumbnail: true)
                                    .frame(width: 64, height: 64).clipShape(RoundedRectangle(cornerRadius: 8)).accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(verbatim: item.recipe.prompt).lineLimit(2)
                                    Text(item.date, format: .dateTime.month(.abbreviated).day().hour().minute()).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }.disabled(session.busy)
                    }
                } header: { Text("Gallery") } footer: { Text("Saved on this device, separately from chats and projects.") }
            }.navigationTitle("Images").scrollDismissesKeyboard(.interactively)
        }
        .onAppear {
            if let seed = studio.imagePromptSeed {
                if studio.library.lastThread == nil || studio.thread != nil { prompt = seed }
                studio.imagePromptSeed = nil
            }
        }
        .task { if provider == nil { providerID = "" }; await session.reload(gallery) }
        .task(id: source) { await prepareSource() }
        .onChange(of: editing) { _, on in if !on { choose(nil) } }
        .onChange(of: studio.library.providers.map(\.id)) { _, _ in if provider == nil { providerID = ""; session.cancel() } }
        .onDisappear { session.suspend() }
    }

    @ViewBuilder private var editInput: some View {
        if let editPreview {
            Image(decorative: editPreview, scale: 1).resizable().scaledToFit().frame(maxHeight: 140)
                .accessibilityLabel("Selected edit image")
        }
        PhotosPicker(selection: Binding(get: {
            if case .photo(let item) = source { return item }; return nil
        }, set: { item in if let item { choose(.photo(item)) } }), matching: .images) {
            Label(source == nil ? "Choose a photo" : "Change photo", systemImage: "photo")
        }
        if source != nil {
            if editPNG == nil && pickingError == nil { ProgressView("Preparing image…") }
            Button("Remove edit image") { choose(nil) }
        }
        if let pickingError { Text(pickingError).font(.footnote).foregroundStyle(Ink.accent) }
    }

    private func choose(_ next: ImageStudioInput?) {
        guard source != next else { return }
        editPNG = nil; editPreview = nil; pickingError = nil; source = next
    }
    private func prepareSource() async {
        guard let selected = source else { return }
        do {
            let data: Data
            switch selected {
            case .photo(let item):
                guard let photo = try await item.loadTransferable(type: ImageStudioPhoto.self) else { throw ImageStudioError.invalidImage }
                data = photo.png
            case .gallery(let id): data = try await gallery.editPNG(id)
            }
            let preview = try await ImageStudioPicture.smallPreview(data)
            try Task.checkCancellation(); guard selected == source else { return }
            editPNG = data; editPreview = preview
        } catch {
            if !Task.isCancelled, selected == source { pickingError = (error as? ImageStudioError ?? .invalidImage).localizedDescription }
        }
    }
    private func reuse(_ item: ImageStudioItem, forEdit: Bool) {
        providerID = studio.provider(item.providerID) == nil ? "" : item.providerID.uuidString
        model = item.recipe.model; aspect = item.recipe.aspect; quality = item.recipe.quality
        prompt = forEdit ? "" : item.recipe.prompt; editing = forEdit; choose(forEdit ? .gallery(item.id) : nil)
    }
}

private struct ImageStudioPicture: View {
    let item: ImageStudioItem
    let gallery: ImageStudioGallery
    let thumbnail: Bool
    @State private var image: CGImage?
    @State private var failed = false

    @ImageStudioIO static func smallPreview(_ data: Data) throws -> CGImage { try ImageStudioMedia.raster(data, maxSide: 320) }

    var body: some View {
        ZStack {
            if let image { Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: thumbnail ? .fill : .fit) }
            else if failed { Image(systemName: "photo.badge.exclamationmark").accessibilityLabel("Preview unavailable") }
            else { ProgressView() }
        }.task(id: item.id) {
            do { let result = try await gallery.preview(item.id, thumbnail: thumbnail); try Task.checkCancellation(); image = result }
            catch { if !Task.isCancelled { failed = true } }
        }
    }
}

@MainActor private struct ImageStudioDetail: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @EnvironmentObject private var studio: Studio
    let item: ImageStudioItem
    let gallery: ImageStudioGallery
    @ObservedObject var session: ImageStudioSession
    let reuse: (Bool) -> Void
    @State private var deleting = false
    @State private var pending: ImageStudioChatTarget?
    @State private var confirming = false
    @State private var attaching: Task<Void, Never>?
    @State private var attachmentError: String?

    var body: some View {
        List {
            ImageStudioPicture(item: item, gallery: gallery, thumbnail: false).frame(maxWidth: .infinity).accessibilityLabel("Saved image")
            Section("Prompt") { Text(verbatim: item.recipe.prompt).textSelection(.enabled) }
            Section("Details") {
                LabeledContent("Provider", value: item.providerName)
                LabeledContent("Model", value: item.recipe.model)
                LabeledContent("Action", value: item.wasEdit ? "Edit" : "Generation")
                LabeledContent("Aspect", value: item.recipe.aspect.rawValue)
                LabeledContent("Quality", value: item.recipe.quality == .automatic ? "Provider default" : item.recipe.quality.rawValue)
                Text(item.date.formatted())
            }
            Section {
                ShareLink(item: gallery.shareURL(for: item.id)) { Label("Share image", systemImage: "square.and.arrow.up") }
                Button(attaching == nil ? "Attach to chat" : "Preparing attachment…") {
                    do {
                        let target = try ImageStudioChatTarget(studio: studio)
                        if target.needsConfirmation { pending = target; confirming = true }
                        else { attach(to: target, confirmed: false) }
                    } catch { attachmentError = error.localizedDescription }
                }
                if let attachmentError { Text(attachmentError).font(.footnote) }
                Button("Reuse prompt and settings") { reuse(false); dismiss() }
                Button("Edit this image") { reuse(true); dismiss() }
                Button("Delete image", role: .destructive) { deleting = true }
                if let error = session.error { Text(error).font(.footnote) }
            }.disabled(attaching != nil)
        }.navigationTitle("Saved image").navigationBarTitleDisplayMode(.inline)
        .alert(pending?.replacesImage == true ? "Replace the chat’s image attachment?" : "Add an image alongside the attached file?", isPresented: $confirming, presenting: pending) { target in
            Button("Cancel", role: .cancel) { pending = nil }
            Button(target.replacesImage ? "Replace image" : "Add image") { pending = nil; attach(to: target, confirmed: true) }
        } message: { _ in Text("The draft text and any attached file will be kept. Review the chat before sending.") }
        .onDisappear { attaching?.cancel(); attaching = nil; pending = nil }
        .confirmationDialog("Delete this image from this device?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete image", role: .destructive) {
                Task { await session.remove(item, from: gallery); if !session.items.contains(where: { $0.id == item.id }) { dismiss() } }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func attach(to target: ImageStudioChatTarget, confirmed: Bool) {
        attachmentError = nil
        attaching = Task {
            defer { attaching = nil }
            do {
                let jpeg = try await gallery.chatJPEG(item.id)
                try Task.checkCancellation()
                guard phase == .active else { throw LocalFailure("Return to Images and try attaching again.") }
                try target.attach(jpeg, to: studio, confirmed: confirmed)
            } catch {
                if !Task.isCancelled { attachmentError = (error as? LocalFailure)?.localizedDescription ?? "Could not prepare this image for chat." }
            }
        }
    }
}
