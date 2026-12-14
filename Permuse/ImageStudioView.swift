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
        .privacySensitive().accessibilityHidden(phase != .active).allowsHitTesting(phase == .active)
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
    @State private var optionsOpen = false
    @State private var returnToPrompt = false
    @Environment(\.dynamicTypeSize) private var type
    @AppMotion private var motion
    private enum Field: Hashable { case prompt, model }
    @FocusState private var focused: Field?

    private var gallery: ImageStudioGallery { ImageStudioGallery(libraryFolder: studio.disk.folder) }
    private var provider: Provider? { studio.provider(UUID(uuidString: providerID)) }
    private var recipe: ImageStudioRecipe {
        ImageStudioRecipe(model: model.trimmingCharacters(in: .whitespacesAndNewlines),
                          prompt: prompt.trimmingCharacters(in: .whitespacesAndNewlines), aspect: aspect, quality: quality)
    }
    private var valid: Bool { (try? recipe.validate()) != nil && provider != nil && (!editing || editPNG != nil) }

    var body: some View {
        NavigationStack {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        masthead
                        composer.id(Field.prompt)
                        gallerySection.padding(.top, 8)
                    }.padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 28)
                        .frame(maxWidth: 760).frame(maxWidth: .infinity)
                }.scrollDismissesKeyboard(.interactively)
                .onAppear {
                    if returnToPrompt { reader.scrollTo(Field.prompt, anchor: .top); returnToPrompt = false }
                }
            }.background { ImageStudioCloth() }
            .navigationTitle("Images").toolbar(.hidden, for: .navigationBar)
        }.foregroundStyle(Ink.paper).tint(Ink.accent)
        .onAppear {
            if let seed = session.consumePromptSeed(from: studio) { prompt = seed }
        }
        .task { if provider == nil { providerID = "" }; await session.reload(gallery) }
        .task(id: source) { await prepareSource() }
        .onChange(of: editing) { _, on in if !on { choose(nil) } }
        .onChange(of: studio.library.providers.map(\.id)) { _, _ in if provider == nil { providerID = ""; session.cancel() } }
        .onDisappear { session.suspend() }
    }

    private var masthead: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                ImageStudioOverline("Image studio")
                Text("Images").font(.system(.largeTitle, design: .serif)).accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            if !type.isAccessibilitySize { ImageStudioPrintMark().frame(width: 70) }
        }.padding(.bottom, 4)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 14) {
                let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 3)) : AnyLayout(HStackLayout(spacing: 3))
                layout { mode(false, "Generate", "sparkles"); mode(true, "Edit", "photo") }
                    .padding(3).background(Ink.canvas, in: RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 7) {
                    ImageStudioOverline(editing ? "Edit prompt" : "Prompt")
                    TextField(editing ? "Describe what to change…" : "Describe the image you want…", text: $prompt, axis: .vertical)
                        .font(.body).lineLimit(3...8).focused($focused, equals: .prompt)
                        .textFieldStyle(.plain).padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Ink.canvas, in: RoundedRectangle(cornerRadius: 10))
                        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(focused == .prompt ? Ink.accent : Ink.line).allowsHitTesting(false) }
                        .accessibilityLabel("Image prompt").accessibilityIdentifier("image-prompt")
                }
                if editing { editInput }
                settings
            }.disabled(session.busy)
            requestControls
        }.padding(16).panel(Ink.surface, radius: 20)
    }

    private func mode(_ edit: Bool, _ title: String, _ symbol: String) -> some View {
        let selected = editing == edit
        return Button {
            withAnimation(motion.reduced ? nil : motion.selection) { editing = edit }
        } label: {
            Label(title, systemImage: symbol).font(.subheadline.weight(.semibold))
                .padding(.horizontal, 8).frame(maxWidth: .infinity).frame(minHeight: 44)
                .foregroundStyle(selected ? Ink.accent : Ink.muted)
                .background(selected ? Ink.surface : .clear, in: RoundedRectangle(cornerRadius: 11))
                .overlay { if selected { RoundedRectangle(cornerRadius: 11).strokeBorder(Ink.accent.opacity(0.55)).allowsHitTesting(false) } }
        }.buttonStyle(Press()).accessibilityLabel(title).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                focused = nil
                withAnimation(motion.reduced ? nil : motion.selection) { optionsOpen.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "slider.horizontal.3").foregroundStyle(Ink.accent).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Image settings").font(.subheadline.weight(.semibold))
                        Text(provider.map { $0.name + " · " + (model.isEmpty ? "Choose model" : model) } ?? "Choose provider")
                            .font(.caption).foregroundStyle(Ink.muted).lineLimit(type.isAccessibilitySize ? nil : 2)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: optionsOpen ? "chevron.up" : "chevron.down").font(.caption.weight(.semibold)).accessibilityHidden(true)
                }.padding(.vertical, 3).frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(Press()).accessibilityHint(optionsOpen ? "Collapses image settings" : "Expands provider, model, aspect and quality options")
            if optionsOpen {
                VStack(alignment: .leading, spacing: 8) {
                    Divider()
                    optionMenu("Provider", provider?.name ?? "Choose provider") {
                        Picker("Provider", selection: $providerID) {
                            Text("Choose provider").tag("")
                            ForEach(studio.library.providers) { Text($0.name).tag($0.id.uuidString) }
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Image model").font(.subheadline).foregroundStyle(Ink.muted)
                        TextField("Exact image model ID", text: $model).font(.body).textInputAutocapitalization(.never)
                            .autocorrectionDisabled().focused($focused, equals: .model).textFieldStyle(.plain)
                            .padding(.horizontal, 10).frame(minHeight: 44).background(Ink.canvas, in: RoundedRectangle(cornerRadius: 8))
                            .accessibilityIdentifier("image-model")
                    }
                    optionMenu("Aspect", aspect.rawValue) {
                        Picker("Aspect", selection: $aspect) { ForEach(ImageStudioAspect.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    }
                    optionMenu("Quality", quality == .automatic ? "Provider default" : quality.rawValue.uppercased()) {
                        Picker("Quality", selection: $quality) {
                            ForEach(ImageStudioQuality.allCases, id: \.self) { level in
                                Text(level == .automatic ? "Provider default" : level.rawValue.uppercased()).tag(level)
                            }
                        }
                    }
                    Text("Only the selected provider receives your prompt and edit image.")
                        .font(.footnote).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                }.padding(.top, 8)
            }
        }
    }

    private func optionMenu<Content: View>(_ label: String, _ value: String, @ViewBuilder content: @escaping () -> Content) -> some View {
        Menu { content() } label: {
            ImageStudioFact(title: label, value: value, disclosure: true).frame(minHeight: 44).contentShape(Rectangle())
        }.accessibilityLabel(label).accessibilityValue(value)
    }

    @ViewBuilder private var requestControls: some View {
        if session.busy {
            VStack(alignment: .leading, spacing: 6) {
                HStack { ImageStudioWorkingMark(); Text(session.status).font(.headline) }
                Button { session.cancel() } label: {
                    Text("Cancel").padding(.horizontal, 12).frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(Press()).foregroundStyle(Ink.accent)
            }
        } else {
            let available = valid && session.ready
            VStack(alignment: .leading, spacing: 7) {
                Button {
                    guard let provider, valid else { return }
                    focused = nil
                    session.start(studio: studio, providerID: provider.id, recipe: recipe, editPNG: editing ? editPNG : nil, gallery: gallery)
                } label: {
                    ImageStudioActionFace(title: editing ? "Edit image" : "Generate image", symbol: editing ? "photo" : "sparkles", primary: true)
                }.buttonStyle(Press()).disabled(!available).accessibilityIdentifier("image-submit")
                if studio.library.providers.isEmpty {
                    Text("Add a provider in Providers to get started.").font(.footnote).foregroundStyle(Ink.muted)
                } else if !prompt.isEmpty, (provider == nil || recipe.model.isEmpty) {
                    Text("Choose a provider and model in Image settings.").font(.footnote).foregroundStyle(Ink.muted)
                } else if prompt.utf8.count > ImageStudioWire.maxPromptBytes {
                    Text("Shorten the prompt to 32 KB or less.").font(.footnote).foregroundStyle(Ink.muted)
                }
            }
            if !session.status.isEmpty { ImageStudioMessage(symbol: "info.circle", text: session.status) }
        }
        if let error = session.error {
            ImageStudioMessage(symbol: "exclamationmark.circle", text: error)
            if !session.ready {
                Button { Task { await session.reload(gallery) } } label: { ImageStudioActionFace(title: "Retry gallery", symbol: "arrow.clockwise") }
                    .buttonStyle(Press())
            }
        }
    }

    private var gallerySection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("Gallery").font(.system(.title, design: .serif)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if !session.items.isEmpty {
                    Text(session.items.count.formatted()).font(.subheadline.monospacedDigit()).foregroundStyle(Ink.muted)
                        .accessibilityLabel("\(session.items.count) saved images")
                }
            }
            if let newest = session.items.first {
                galleryLink(newest, featured: true)
                if session.items.count > 1 {
                    let column = type >= .xxxLarge ? GridItem(.flexible()) : GridItem(.adaptive(minimum: 140), spacing: 12)
                    LazyVGrid(columns: [column], alignment: .leading, spacing: 14) {
                        ForEach(session.items.dropFirst()) { item in galleryLink(item, featured: false) }
                    }
                }
            } else if session.ready {
                VStack(alignment: .leading, spacing: 8) {
                    Image(systemName: "rectangle.stack").font(.title2).foregroundStyle(Ink.accent).accessibilityHidden(true)
                    Text("No saved images yet").font(.headline)
                    Text("Your finished images will appear here.").font(.subheadline).foregroundStyle(Ink.muted)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(18)
                    .background(Ink.canvas, in: RoundedRectangle(cornerRadius: 14))
                    .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Ink.muted.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 4])).allowsHitTesting(false) }
            } else if session.error != nil {
                ImageStudioMessage(symbol: "lock", text: "Gallery unavailable.")
            } else {
                HStack { ImageStudioWorkingMark(); Text("Loading gallery…").font(.subheadline) }
            }
            Label("Saved on this device, separately from chats and projects.", systemImage: "iphone")
                .font(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func galleryLink(_ item: ImageStudioItem, featured: Bool) -> some View {
        NavigationLink {
            ImageStudioDetail(item: item, gallery: gallery, session: session) { edit in reuse(item, forEdit: edit) }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                // The mat owns the size and hit bounds, not the source image's aspect ratio.
                Rectangle().fill(Ink.canvas).aspectRatio(featured ? 1.65 : 1.12, contentMode: .fit)
                    .overlay {
                        ImageStudioPicture(item: item, gallery: gallery, thumbnail: !featured, crops: true)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }.clipped()
                VStack(alignment: .leading, spacing: 4) {
                    if featured { ImageStudioOverline("Latest image") }
                    Text(verbatim: item.recipe.prompt).font(featured ? .headline : .subheadline.weight(.medium))
                        .lineLimit(type.isAccessibilitySize ? nil : 2)
                    Text(item.date, format: .dateTime.month(.abbreviated).day().hour().minute()).font(.caption).foregroundStyle(Ink.muted)
                }.padding(featured ? 14 : 10).frame(maxWidth: .infinity, alignment: .leading)
            }.background(Ink.surface).clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Ink.line).allowsHitTesting(false) }
                .contentShape(RoundedRectangle(cornerRadius: 14))
        }.buttonStyle(Press()).disabled(session.busy)
            .accessibilityLabel(Text(verbatim: item.recipe.prompt)).accessibilityValue(item.date.formatted()).accessibilityHint("Opens the saved image")
    }

    private var editInput: some View {
        VStack(alignment: .leading, spacing: 7) {
            ImageStudioOverline("Source image")
            if let editPreview {
                Image(editPreview, scale: 1, label: Text("Selected edit image")).resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 180)
                    .background(Ink.canvas, in: RoundedRectangle(cornerRadius: 10))
            }
            let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                PhotosPicker(selection: Binding(get: {
                    if case .photo(let item) = source { return item }; return nil
                }, set: { item in if let item { choose(.photo(item)) } }), matching: .images) {
                    ImageStudioActionFace(title: source == nil ? "Choose a photo" : "Change photo", symbol: "photo")
                }
                if source != nil {
                    Button { choose(nil) } label: {
                        Label("Remove", systemImage: "minus.circle").font(.subheadline).foregroundStyle(Ink.muted)
                            .padding(.horizontal, 6).frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(Press()).accessibilityLabel("Remove edit image")
                }
            }
            if source != nil, editPNG == nil, pickingError == nil {
                HStack { ImageStudioWorkingMark(); Text("Preparing image…").font(.footnote) }
            }
            if let pickingError { ImageStudioMessage(symbol: "exclamationmark.circle", text: pickingError) }
        }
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
            let preview = try await ImageStudioMedia.editPreview(data)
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
        returnToPrompt = true
    }
}

private struct ImageStudioPicture: View {
    let item: ImageStudioItem
    let gallery: ImageStudioGallery
    let thumbnail: Bool
    var crops = false
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image { Image(image, scale: 1, label: Text("Saved image")).resizable().aspectRatio(contentMode: crops ? .fill : .fit) }
            else if failed { Label("Preview unavailable", systemImage: "photo").font(.caption).foregroundStyle(Ink.muted).padding(8) }
            else { HStack { ImageStudioWorkingMark() }.accessibilityElement(children: .ignore).accessibilityLabel("Loading image") }
        }.task(id: item.id) {
            image = nil; failed = false
            do { let result = try await gallery.preview(item.id, thumbnail: thumbnail); try Task.checkCancellation(); image = result }
            catch { if !Task.isCancelled { failed = true } }
        }
    }
}

@MainActor private struct ImageStudioDetail: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var type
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
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 9) {
                    ImageStudioPicture(item: item, gallery: gallery, thumbnail: false)
                        .frame(maxWidth: .infinity, minHeight: 160, maxHeight: 520).padding(9)
                        .panel(Ink.surface, radius: 12)
                    Text(item.date.formatted(date: .long, time: .shortened)).font(.caption).foregroundStyle(Ink.muted)
                }
                imageActions
                VStack(alignment: .leading, spacing: 8) {
                    ImageStudioOverline("Prompt").accessibilityAddTraits(.isHeader)
                    Text(verbatim: item.recipe.prompt).font(.system(.title3, design: .serif)).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                recipeDetails
                Button(role: .destructive) { deleting = true } label: {
                    Label("Delete image", systemImage: "trash").font(.subheadline.weight(.medium))
                        .foregroundStyle(.red).padding(.horizontal, 8).frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(Press()).disabled(attaching != nil)
            }.padding(20).frame(maxWidth: 760).frame(maxWidth: .infinity)
        }.background { ImageStudioCloth() }
        .navigationTitle("Saved image").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar).toolbarBackground(Ink.canvas, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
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

    private var imageActions: some View {
        VStack(alignment: .leading, spacing: 9) {
            let layout = type >= .xxxLarge ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                Button {
                    do {
                        let target = try ImageStudioChatTarget(studio: studio)
                        if target.needsConfirmation { pending = target; confirming = true }
                        else { attach(to: target, confirmed: false) }
                    } catch { attachmentError = error.localizedDescription }
                } label: {
                    ImageStudioActionFace(title: attaching == nil ? "Attach to chat" : "Preparing attachment…", symbol: "paperclip", primary: true)
                }.buttonStyle(Press())
                ShareLink(item: gallery.shareURL(for: item.id)) {
                    ImageStudioActionFace(title: "Share image", symbol: "square.and.arrow.up")
                }.buttonStyle(Press())
            }
            if let attachmentError { ImageStudioMessage(symbol: "exclamationmark.circle", text: attachmentError) }
            if let error = session.error { ImageStudioMessage(symbol: "exclamationmark.circle", text: error) }
        }.disabled(attaching != nil)
    }

    private var recipeDetails: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Details").font(.system(.title2, design: .serif)).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 2) {
                ImageStudioFact(title: "Provider", value: item.providerName)
                ImageStudioFact(title: "Model", value: item.recipe.model)
                ImageStudioFact(title: "Action", value: item.wasEdit ? "Edit" : "Generation")
                ImageStudioFact(title: "Aspect", value: item.recipe.aspect.rawValue)
                ImageStudioFact(title: "Quality", value: item.recipe.quality == .automatic ? "Provider default" : item.recipe.quality.rawValue)
                Divider().padding(.vertical, 6)
                reuseButton("Reuse prompt and settings", "arrow.counterclockwise", edit: false)
                reuseButton("Edit this image", "photo", edit: true)
            }.padding(14).panel(Ink.surface, radius: 16)
        }
    }

    private func reuseButton(_ title: String, _ symbol: String, edit: Bool) -> some View {
        Button { reuse(edit); dismiss() } label: {
            Label(title, systemImage: symbol).font(.subheadline.weight(.medium)).foregroundStyle(Ink.accent)
                .frame(maxWidth: .infinity, alignment: .leading).frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(Press()).disabled(attaching != nil)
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
