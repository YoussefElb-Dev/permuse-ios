import Observation
import PhotosUI
import SwiftUI

/// Tab changes must not discard a paid render or its prompt. Tearing down the
/// unlocked workspace, entering the background, and explicit Cancel still stop it.
struct ImageStudioLifetime: ViewModifier {
    @EnvironmentObject private var studio: Studio
    @Environment(\.scenePhase) private var phase
    @ObservedObject var session: ImageStudioSession

    func body(content: Content) -> some View {
        content
            .liveStatus(.image, active: session.busy, in: studio)
            .onChange(of: phase) { _, phase in if phase == .background { session.suspend() } }
            .onDisappear { session.suspend() }
    }
}

@MainActor struct ImageStudioView: View {
    @ObservedObject var session: ImageStudioSession
    @EnvironmentObject private var studio: Studio
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if phase == .background { Color.black }
            else if studio.locked || studio.ephemeral {
                ContentUnavailableView("Images unavailable", systemImage: "lock", description: Text("Open your unlocked local library to use Images."))
            } else { ImageStudioWorkspace(studio: studio, session: session, draft: session.draft).id(studio.disk.folder) }
        }
        .privacySensitive().accessibilityHidden(phase != .active).allowsHitTesting(phase == .active)
        .overlay { if phase != .active { Color.black.ignoresSafeArea() } }
    }
}

enum ImageStudioInput: Equatable { case photo(PhotosPickerItem), gallery(UUID) }

/// Editable state belongs to the unlocked workspace, even when the material
/// navigator has removed the Images view from the hierarchy.
@Observable final class ImageStudioDraft {
    var prompt = ""
    var aspect: ImageStudioAspect = .automatic
    var quality: ImageStudioQuality = .automatic
    var variationID: UUID?
    var editing = false
    var source: ImageStudioInput?
}

@MainActor private struct ImageStudioWorkspace: View {
    @ObservedObject var studio: Studio
    @ObservedObject var session: ImageStudioSession
    @AppStorage("images.provider") private var providerID = ""
    @AppStorage("images.model") private var model = "gpt-image-1"
    @Bindable var draft: ImageStudioDraft
    @State private var proposedPrompt: String?
    @State private var showingTree = false

    private var source: ImageStudioInput? { draft.source }
    private var editing: Bool { draft.editing }
    private var prompt: String { draft.prompt }
    private var variationID: UUID? { draft.variationID }

    private var parentID: UUID? {
        if editing {
            if case .gallery(let id)? = source { return id }
            return nil
        }
        return variationID
    }
    @State private var pickedEditImage: PhotosPickerItem?
    @State private var sourceRevision = UUID()
    @State private var editPNG: Data?
    @State private var editPreview: CGImage?
    @State private var pickingError: String?
    @State private var optionsOpen = false
    @State private var selectedPrint: ImageStudioItem?
    @State private var returnToPrompt = false
    @Environment(\.dynamicTypeSize) private var type
    @AppMotion private var motion
    private enum Field: Hashable { case prompt, model }
    @FocusState private var focused: Field?

    private var gallery: ImageStudioGallery { ImageStudioGallery(libraryFolder: studio.disk.folder) }
    private var provider: Provider? { studio.provider(UUID(uuidString: providerID)) }
    private var recipe: ImageStudioRecipe {
        ImageStudioRecipe(model: model.trimmingCharacters(in: .whitespacesAndNewlines),
                          prompt: prompt.trimmingCharacters(in: .whitespacesAndNewlines), aspect: draft.aspect, quality: draft.quality)
    }
    private var valid: Bool { (try? recipe.validate()) != nil && provider != nil && (!editing || editPNG != nil) }

    var body: some View {
        ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        header
                        composer.id(Field.prompt)
                        if !editing && !session.busy && session.items.isEmpty {
                            inspiration
                        }
                        gallerySection
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    .padding(.bottom, 24)
                    .frame(maxWidth: 700)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: selectedPrint?.id) { _, current in
                    if returnToPrompt && current == nil {
                        reader.scrollTo(Field.prompt, anchor: .top)
                        returnToPrompt = false
                    }
                }
        }
        .background(Ink.canvas)
        .sheet(item: $selectedPrint) { item in
            NavigationStack {
                ImageStudioDetail(item: item, gallery: gallery, session: session) { edit in reuse(item, forEdit: edit) }
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { selectedPrint = nil } } }
            }.environmentObject(studio)
        }
        .foregroundStyle(Ink.paper)
        .tint(Ink.accent)
        .onAppear {
            if let seed = session.consumePromptSeed(from: studio) {
                if !prompt.isEmpty && seed != prompt { proposedPrompt = seed }
                else { usePrompt(seed) }
            }
        }
        .task { if provider == nil { providerID = "" }; await session.reload(gallery) }
        .task(id: sourceRevision) { await prepareSource() }
        .onChange(of: editing) { _, on in if !on { choose(nil) } else { draft.variationID = nil } }
        .onChange(of: session.items.map(\.id)) { _, ids in
            if let variationID, !ids.contains(variationID) { draft.variationID = nil }
            if case .gallery(let id)? = source, !ids.contains(id) { choose(nil) }
        }
        .onChange(of: studio.library.providers.map(\.id)) { _, _ in if provider == nil { providerID = ""; session.cancel() } }
        .alert("Replace this prompt?", isPresented: Binding(get: { proposedPrompt != nil }, set: { if !$0 { proposedPrompt = nil } }), presenting: proposedPrompt) { replacement in
            Button("Replace") { usePrompt(replacement) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("This will replace the current prompt. You can edit it before generating.") }
    }

    private func usePrompt(_ text: String) {
        draft.editing = false
        draft.variationID = nil
        draft.prompt = text
        choose(nil)
    }

    private var header: some View {
        let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                                     : AnyLayout(HStackLayout(alignment: .center, spacing: 10))
        return layout {
            Text("Images").font(.largeTitle.bold()).tracking(-0.8)
                .foregroundStyle(Ink.paper).accessibilityAddTraits(.isHeader)
            if type < .xxLarge { Spacer(minLength: 0) }
            Picker("Mode", selection: $draft.editing) {
                Text("Generate").tag(false)
                Text("Edit").tag(true)
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: type >= .xxLarge ? .infinity : 172)
            .disabled(session.busy)
        }.padding(.top, 2)
    }

    private var inspiration: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Try a prompt").font(.title3.weight(.semibold)).tracking(-0.4).accessibilityAddTraits(.isHeader)
            let columns = type.isAccessibilitySize ? 1 : 3
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns), spacing: 12) {
                example("Prism", prompt: "A sculptural loop of clear glass ribbon twisting into a knot. Crisp silver reflections against a pure black studio backdrop.")
                example("Lunar", prompt: "A silver moon rising above snowcapped mountains and a sea of midnight-blue clouds. A quiet telephoto landscape on film.")
                example("Bloom", prompt: "A close-up of a single white parrot tulip against deep black. Light shines through the ruffled petals like champagne silk.")
            }
        }
    }

    private func example(_ name: String, prompt sample: String) -> some View {
        Button {
            if prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { usePrompt(sample) }
            else if prompt != sample { proposedPrompt = sample }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Image(name).resizable().scaledToFit().aspectRatio(1, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Ink.line, lineWidth: 0.7) }
                HStack(spacing: 4) {
                    Text(name).font(.subheadline.weight(.medium))
                    Image(systemName: "arrow.up.left").font(.system(size: 10, weight: .semibold))
                }.foregroundStyle(Ink.muted).padding(.leading, 4)
            }
        }
        .buttonStyle(Press()).revealItem(name == "Prism" ? 0 : (name == "Lunar" ? 1 : 2))
        .accessibilityLabel("Try " + name)
        .accessibilityValue(sample).accessibilityHint("Fills your prompt without sending it.")
        .accessibilityIdentifier("prompt-" + name)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 14) {
            if editing { editInput }
            else if let variationID, let parent = session.items.first(where: { $0.id == variationID }) {
                HStack {
                    ImageStudioPicture(item: parent, gallery: gallery, thumbnail: true, crops: true)
                        .frame(width: 48, height: 48).clipped()
                    Text("Variation · prompt and settings only").font(.caption)
                    Spacer()
                    Button("Unlink") { draft.variationID = nil }.disabled(session.busy)
                }
            }

            let hint = editing ? "Describe what to change…" : "Describe the image you want…"
            TextField("Image prompt", text: $draft.prompt, prompt: Text(hint).foregroundColor(Ink.muted), axis: .vertical)
                .font(.body)
                .lineLimit(3...8)
                .focused($focused, equals: .prompt)
                .textFieldStyle(.plain)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Ink.canvas.opacity(0.65), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(focused == .prompt ? Ink.accent.opacity(0.7) : Ink.line, lineWidth: 0.8)
                        .allowsHitTesting(false)
                }
                .accessibilityLabel("Image prompt")
                .accessibilityIdentifier("image-prompt")
                .disabled(session.busy)

            settings.disabled(session.busy)
            requestControls
        }
        .padding(14)
        .floating(26, prominent: true)
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                focused = nil
                withAnimation(motion.reduced ? nil : motion.selection) { optionsOpen.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "slider.horizontal.3").foregroundStyle(Ink.muted).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(provider == nil ? "Choose provider" : "Image settings")
                            .font(.body.weight(.medium)).foregroundStyle(Ink.paper)
                        Text(provider.map { $0.name + " · " + (model.isEmpty ? "Choose model" : model) } ?? "Model, aspect and quality")
                            .font(.caption).foregroundStyle(Ink.muted).lineLimit(type.isAccessibilitySize ? nil : 1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: optionsOpen ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Ink.muted)
                        .accessibilityHidden(true)
                }
                .padding(.vertical, 3)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(Press())
            .accessibilityIdentifier("image-settings")
            .accessibilityHint(optionsOpen ? "Collapses image settings" : "Expands provider, model, aspect and quality options")

            if optionsOpen {
                VStack(alignment: .leading, spacing: 10) {
                    Divider().overlay(Ink.line)
                    optionMenu("Provider", provider?.name ?? "Choose provider") {
                        Picker("Provider", selection: $providerID) {
                            Text("Choose provider").tag("")
                            ForEach(studio.library.providers) { Text($0.name).tag($0.id.uuidString) }
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Model ID").font(.caption.weight(.medium)).foregroundStyle(Ink.muted)
                        TextField("Exact image model ID", text: $model)
                            .font(.body)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($focused, equals: .model)
                            .textFieldStyle(.plain)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .background(Ink.canvas.opacity(0.65), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Ink.line, lineWidth: 0.7).allowsHitTesting(false) }
                            .accessibilityIdentifier("image-model")
                    }
                    optionMenu("Aspect", draft.aspect.rawValue) {
                        Picker("Aspect", selection: $draft.aspect) {
                            ForEach(ImageStudioAspect.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                    }
                    optionMenu("Quality", draft.quality == .automatic ? "Provider default" : draft.quality.rawValue.uppercased()) {
                        Picker("Quality", selection: $draft.quality) {
                            ForEach(ImageStudioQuality.allCases, id: \.self) { level in
                                Text(level == .automatic ? "Provider default" : level.rawValue.uppercased()).tag(level)
                            }
                        }
                    }
                    Text("Only the selected provider receives your prompt and edit image.")
                        .font(.footnote).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                }.padding(.top, 6)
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
            HStack {
                ResponseWave()
                Text(session.status).font(.subheadline.weight(.medium))
                Spacer()
                Button("Cancel") { session.cancel() }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Ink.accent)
                    .frame(minHeight: 44)
            }
        } else {
            let available = valid && session.ready
            VStack(alignment: .leading, spacing: 7) {
                Button {
                    guard let provider, valid else { return }
                    focused = nil
                    session.start(studio: studio, providerID: provider.id, recipe: recipe, editPNG: editing ? editPNG : nil, gallery: gallery, parentID: parentID)
                } label: {
                    ImageStudioActionFace(title: editing ? "Edit image" : "Generate image", symbol: editing ? "photo" : "sparkles", primary: true)
                }
                .buttonStyle(Press())
                .disabled(!available)
                .accessibilityIdentifier("image-submit")

                if studio.library.providers.isEmpty {
                    Button("Connect an image provider", systemImage: "plus.circle") { focused = nil; studio.tab = .providers }
                        .font(.subheadline.weight(.medium)).frame(minHeight: 44).frame(maxWidth: .infinity)
                } else if prompt.utf8.count > ImageStudioWire.maxPromptBytes {
                    Text("Shorten the prompt to 32 KB or less.").font(.footnote).foregroundStyle(Ink.muted)
                }
            }
            if !session.status.isEmpty { ImageStudioMessage(symbol: "info.circle", text: session.status) }
        }
        if let error = session.error {
            ImageStudioMessage(symbol: "exclamationmark.circle", text: error)
            if !session.ready {
                Button { Task { await session.reload(gallery) } } label: {
                    ImageStudioActionFace(title: "Retry gallery", symbol: "arrow.clockwise")
                }.buttonStyle(Press())
            }
        }
    }

    private var gallerySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Saved")
                    .font(.title3.weight(.semibold)).tracking(-0.4)
                    .foregroundStyle(Ink.paper)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if !session.items.isEmpty {
                    Text(session.items.count.formatted())
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Ink.muted)
                        .accessibilityLabel("\(session.items.count) saved images")
                }
            }

            if !session.items.isEmpty {
                Picker("Gallery layout", selection: $showingTree) {
                    Text("Grid").tag(false)
                    Text("Version tree").tag(true)
                }.pickerStyle(.segmented)
                if showingTree { versionTree } else { galleryGrid }
            } else if session.ready {
                HStack(spacing: 12) {
                    Image(systemName: "photo.on.rectangle")
                        .font(.title3)
                        .foregroundStyle(Ink.muted)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("No saved images yet").font(.subheadline.weight(.medium)).foregroundStyle(Ink.paper)
                        Text("Finished images are saved locally on this iPhone.").font(.footnote).foregroundStyle(Ink.muted)
                    }
                    Spacer(minLength: 0)
                }
                .padding(16)
                .panel(Ink.surface, radius: 18)
            } else if session.error != nil {
                ImageStudioMessage(symbol: "lock", text: "Gallery unavailable.")
            } else {
                HStack(spacing: 8) { ImageStudioWorkingMark(); Text("Loading gallery…").font(.subheadline).foregroundStyle(Ink.muted) }
            }
        }
    }

    private var galleryGrid: some View {
        let columns = type >= .xxxLarge
            ? [GridItem(.flexible())]
            : [GridItem(.adaptive(minimum: 155), spacing: 12)]
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
            ForEach(session.items) { item in galleryCard(item) }
        }
    }

    private var versionTree: some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            ForEach(ImageStudioTree.rows(session.items)) { row in
                Button { selectedPrint = row.item } label: {
                    HStack(spacing: 10) {
                        if row.depth > 0 {
                            Image(systemName: "arrow.turn.down.right").foregroundStyle(Ink.accent)
                        }
                        ImageStudioPicture(item: row.item, gallery: gallery, thumbnail: true, crops: true)
                            .frame(width: 60, height: 60).clipShape(RoundedRectangle(cornerRadius: 10))
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(row.path) · \(row.item.actionName)").font(.caption.weight(.semibold))
                                .foregroundStyle(Ink.accent).lineLimit(1).truncationMode(.middle)
                            Text(verbatim: row.item.recipe.prompt).font(.subheadline).lineLimit(2)
                        }
                        Spacer(minLength: 0)
                    }.padding(8).background(Ink.raised, in: RoundedRectangle(cornerRadius: 12))
                }.buttonStyle(Press()).padding(.leading, CGFloat(min(5, row.depth)) * 12)
            }
        }
    }

    private func galleryCard(_ item: ImageStudioItem) -> some View {
        Button { selectedPrint = item } label: {
            VStack(alignment: .leading, spacing: 0) {
                Rectangle()
                    .fill(Ink.canvas)
                    .aspectRatio(1.0, contentMode: .fit)
                    .overlay {
                        ImageStudioPicture(item: item, gallery: gallery, thumbnail: true, crops: true)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                    .clipped()
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: item.recipe.prompt)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Ink.paper)
                        .lineLimit(type.isAccessibilitySize ? nil : 2)
                    Text(item.date, format: .dateTime.month(.abbreviated).day().hour().minute())
                        .font(.caption)
                        .foregroundStyle(Ink.muted)
                }
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .panel(Ink.surface, radius: 16)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(Press())
        .disabled(session.busy)
        .accessibilityLabel(Text(verbatim: item.recipe.prompt))
        .accessibilityValue(item.date.formatted())
        .accessibilityHint("Opens the saved image")
    }

    private var editInput: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let editPreview {
                Image(editPreview, scale: 1, label: Text("Selected edit image"))
                    .resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 180)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                let pickerTitle = source == nil ? "Choose a photo" : "Change photo"
                PhotosPicker(selection: $pickedEditImage, matching: .images, preferredItemEncoding: .compatible) {
                    ImageStudioActionFace(title: pickerTitle, symbol: "photo")
                }
                .onChange(of: pickedEditImage) { _, item in
                    guard let item else { return }
                    choose(.photo(item))
                    pickedEditImage = nil
                }
                if source != nil {
                    Button { choose(nil) } label: {
                        Label("Remove", systemImage: "minus.circle")
                            .font(.subheadline).foregroundStyle(Ink.muted)
                            .padding(.horizontal, 6).frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(Press()).accessibilityLabel("Remove edit image")
                }
            }
            if source != nil, editPNG == nil, pickingError == nil {
                HStack(spacing: 8) { ImageStudioWorkingMark(); Text("Preparing image…").font(.footnote).foregroundStyle(Ink.muted) }
            }
            if let pickingError { ImageStudioMessage(symbol: "exclamationmark.circle", text: pickingError) }
        }
    }

    private func choose(_ next: ImageStudioInput?) {
        guard source != next || pickingError != nil else { return }
        editPNG = nil; editPreview = nil; pickingError = nil; draft.source = next; sourceRevision = UUID()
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
        model = item.recipe.model; draft.aspect = item.recipe.aspect; draft.quality = item.recipe.quality
        draft.variationID = forEdit ? nil : item.id
        draft.prompt = forEdit ? "" : item.recipe.prompt; draft.editing = forEdit; choose(forEdit ? .gallery(item.id) : nil)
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
                VStack(alignment: .leading, spacing: 8) {
                    ImageStudioPicture(item: item, gallery: gallery, thumbnail: false)
                        .frame(maxWidth: .infinity, minHeight: 160, maxHeight: 520)
                        .padding(8)
                        .panel(Ink.surface, radius: 16)
                    Text(item.date.formatted(date: .long, time: .shortened)).font(.caption).foregroundStyle(Ink.muted)
                }
                imageActions
                VStack(alignment: .leading, spacing: 6) {
                    ImageStudioOverline("Prompt").accessibilityAddTraits(.isHeader)
                    Text(verbatim: item.recipe.prompt).font(.body).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                recipeDetails
                Button(role: .destructive) { deleting = true } label: {
                    Label("Delete image", systemImage: "trash").font(.subheadline.weight(.medium))
                        .foregroundStyle(.red).padding(.horizontal, 8).frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(Press()).disabled(attaching != nil)
            }.padding(18).frame(maxWidth: 700).frame(maxWidth: .infinity)
        }
        .background(Ink.canvas)
        .navigationTitle("Saved image")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .alert("Attach to chat?", isPresented: $confirming, presenting: pending) { target in
            if target.canAppend {
                Button("Add image") { pending = nil; attach(to: target, confirmed: true, append: true) }
            }
            if target.replacesImage {
                Button("Replace first photo", role: .destructive) { pending = nil; attach(to: target, confirmed: true) }
            }
            Button("Cancel", role: .cancel) { pending = nil }
        } message: { target in
            Text(target.canAppend ? "Your draft text and original file will stay in place. Review the chat before sending." : "All four photo slots are full. Replace the first photo or remove a photo in Chat.")
        }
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
            Text("Details").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 2) {
                ImageStudioFact(title: "Provider", value: item.providerName)
                ImageStudioFact(title: "Model", value: item.recipe.model)
                ImageStudioFact(title: "Action", value: item.actionName)
                ImageStudioFact(title: "Aspect", value: item.recipe.aspect.rawValue)
                ImageStudioFact(title: "Quality", value: item.recipe.quality == .automatic ? "Provider default" : item.recipe.quality.rawValue)
                Divider().overlay(Ink.line).padding(.vertical, 6)
                reuseButton("Variation · reuse prompt and settings", "arrow.counterclockwise", edit: false)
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

    private func attach(to target: ImageStudioChatTarget, confirmed: Bool, append: Bool = false) {
        attachmentError = nil
        attaching = Task {
            defer { attaching = nil }
            do {
                let jpeg = try await gallery.chatJPEG(item.id)
                try Task.checkCancellation()
                guard phase == .active else { throw LocalFailure("Return to Images and try attaching again.") }
                try target.attach(jpeg, to: studio, confirmed: confirmed, append: append)
                dismiss()
            } catch {
                if !Task.isCancelled { attachmentError = (error as? LocalFailure)?.localizedDescription ?? "Could not prepare this image for chat." }
            }
        }
    }
}
