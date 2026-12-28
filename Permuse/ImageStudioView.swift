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
            .onReceive(NotificationCenter.default.publisher(for: ImageStudioNotifications.openGallery)) { _ in
                if !studio.locked && !studio.ephemeral { studio.tab = .images }
            }
            .onChange(of: phase) { _, phase in if phase == .background { session.suspend() } }
            .onDisappear { session.suspend() }
    }
}

@MainActor struct ImageStudioView: View {
    @ObservedObject var session: ImageStudioSession
    @EnvironmentObject private var studio: Studio
    @Environment(\.scenePhase) private var phase
    @AppStorage("images.provider") private var providerID = ""

    var body: some View {
        Group {
            if phase == .background { Color.black }
            else if studio.locked || studio.ephemeral {
                ContentUnavailableView("Images unavailable", systemImage: "lock", description: Text("Open your unlocked local library to use Images."))
            } else {
                // Keep catalog sorting outside the view that observes every prompt keystroke.
                let provider = studio.provider(UUID(uuidString: providerID))
                let automatic = provider.flatMap { ImageModelChoices(provider: $0, editing: session.draft.editing).automatic }
                ImageStudioWorkspace(studio: studio, session: session, providerID: $providerID,
                                     automaticModel: automatic, draft: session.draft)
                    .id(studio.disk.folder)
            }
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
    var style: ImageStudioStyle?
    var aspect: ImageStudioAspect = .automatic
    var quality: ImageStudioQuality = .automatic
    var variationID: UUID?
    var editing = false
    var source: ImageStudioInput?
}

@MainActor private struct ImageStudioWorkspace: View {
    @Environment(\.scenePhase) private var phase
    @ObservedObject var studio: Studio
    @ObservedObject var session: ImageStudioSession
    @Binding var providerID: String
    let automaticModel: String?
    // An empty preference follows the catalog. Existing explicit IDs stay pinned.
    @AppStorage("images.model") private var model = ""
    @State private var choosingModel = false
    @Bindable var draft: ImageStudioDraft
    @State private var proposedPrompt: String?

    /// Keep retry explicit and scoped to the exact draft that failed. The
    /// revision identifies the edit selection without retaining extra bytes.
    private struct RenderSelection: Equatable {
        let providerID: UUID
        let base: String
        let recipe: ImageStudioRecipe
        let editing: Bool
        let sourceRevision: UUID
        let parentID: UUID?
    }
    @State private var submitted: RenderSelection?
    @State private var confirmingRetry = false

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
    private enum Field: Hashable { case prompt }
    @FocusState private var focused: Field?

    private var gallery: ImageStudioGallery { ImageStudioGallery(libraryFolder: studio.disk.folder) }
    private var provider: Provider? { studio.provider(UUID(uuidString: providerID)) }
    private var needsConnection: Bool { studio.library.providers.isEmpty }
    // Keep an applied style and its actual prompt additions visible before sending.
    private var styleInSettings: Bool { type.isAccessibilitySize || needsConnection }
    private var providerSelection: Binding<String> {
        Binding(get: { providerID }, set: { next in
            guard next != providerID else { return }
            model = ""
            providerID = next
        })
    }

    var body: some View {
        ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Space.lg) {
                        header
                        composer.id(Field.prompt)
                        if !editing && !session.busy && session.ready && session.items.isEmpty {
                            inspiration
                        }
                        ImageStudioShelf(session: session, gallery: gallery, selectedPrint: $selectedPrint)
                    }
                    .padding(.horizontal, Space.md)
                    .padding(.top, Space.md)
                    .padding(.bottom, Space.lg)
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
        .environment(\.motionSurfaceVisible, studio.tab == .images && selectedPrint == nil && !choosingModel)
        .sheet(isPresented: $choosingModel) {
            if let provider {
                ImageModelPicker(studio: studio, providerID: provider.id, editing: editing, selection: $model)
            }
        }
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
        .onChange(of: session.busy) { _, busy in
            if !busy && session.error == nil { submitted = nil }
        }
        .onChange(of: editing) { _, on in if !on { choose(nil) } else { draft.variationID = nil } }
        .onChange(of: session.items.map(\.id)) { _, ids in
            if let variationID, !ids.contains(variationID) { draft.variationID = nil }
            if case .gallery(let id)? = source, !ids.contains(id) { choose(nil) }
        }
        .onChange(of: studio.library.providers.map(\.id)) { _, _ in
            if provider == nil { choosingModel = false; providerID = ""; session.cancel() }
        }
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

    @ViewBuilder private var header: some View {
        let title = Text("Images").font(.largeTitle.bold()).tracking(-0.8)
            .foregroundStyle(Ink.paper).accessibilityAddTraits(.isHeader)
        let stacked = VStack(alignment: .leading, spacing: Space.sm) {
            title
            if type.isAccessibilitySize {
                HStack(spacing: Space.sm) {
                    Text("Mode").font(.subheadline).foregroundStyle(Ink.muted).accessibilityHidden(true)
                    modePicker.pickerStyle(.menu).frame(minHeight: 44)
                }
            } else {
                modePicker.pickerStyle(.segmented)
            }
        }
        if type >= .xxLarge {
            stacked
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.sm) {
                    title.fixedSize()
                    Spacer(minLength: 0)
                    modePicker.pickerStyle(.segmented).frame(width: 176)
                }
                stacked
            }
        }
    }

    private var modePicker: some View {
        Picker("Mode", selection: $draft.editing) {
            Text("Generate").tag(false)
            Text("Edit").tag(true)
        }.disabled(session.busy)
    }

    private var inspiration: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            Text("Try a prompt").font(.title3.weight(.semibold)).tracking(-0.4).accessibilityAddTraits(.isHeader)
            let columns = type >= .xxLarge ? 1 : 3
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.sm), count: columns), spacing: Space.sm) {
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
            let singleColumn = type >= .xxLarge
            let layout = singleColumn ? AnyLayout(HStackLayout(spacing: Space.md)) : AnyLayout(VStackLayout(alignment: .leading, spacing: Space.sm))
            layout {
                Image(name).resizable().scaledToFit().aspectRatio(1, contentMode: .fit)
                    .frame(width: singleColumn ? 64 : nil)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Ink.line, lineWidth: 0.7) }
                HStack(spacing: Space.xs) {
                    Text(name).font(.subheadline.weight(.medium))
                    Image(systemName: "arrow.up.left").font(.caption.weight(.semibold)).foregroundStyle(Ink.muted)
                }.foregroundStyle(Ink.paper)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(Press()).revealItem(name == "Prism" ? 0 : (name == "Lunar" ? 1 : 2))
        .accessibilityLabel("Try " + name)
        .accessibilityValue(sample).accessibilityHint("Fills your prompt without sending it.")
        .accessibilityIdentifier("prompt-" + name)
    }

    private var currentRecipe: ImageStudioRecipe {
        let pinned = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let selected = pinned.isEmpty ? automaticModel : pinned
        return ImageStudioRecipe(model: selected ?? "", prompt: prompt.trimmingCharacters(in: .whitespacesAndNewlines),
                                 aspect: draft.aspect, quality: draft.quality, style: draft.style)
    }

    private var composer: some View {
        let recipe = currentRecipe
        let automatic = model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let modelTitle = recipe.model.isEmpty ? "Choose model" : (automatic ? "Auto · " : "") + recipe.model
        return VStack(alignment: .leading, spacing: Space.md) {
            if editing { editInput.disabled(session.busy) }
            else if let variationID, let parent = session.items.first(where: { $0.id == variationID }) {
                HStack {
                    ImageStudioPicture(item: parent, gallery: gallery, thumbnail: true, crops: true)
                        .frame(width: 48, height: 48).clipped()
                    Text("Variation · prompt and settings only").font(.caption)
                    Spacer()
                    Button("Unlink") { draft.variationID = nil }.disabled(session.busy)
                }
            }

            promptEditor
            VStack(alignment: .leading, spacing: Space.sm) {
                if !styleInSettings || (!optionsOpen && draft.style != nil) { stylePicker }
                settings(modelTitle: modelTitle)
            }.disabled(session.busy)
            requestControls(recipe: recipe)
        }
        .padding(Space.md)
        .floating(24, prominent: true)
    }

    private var promptEditor: some View {
        let title = editing ? "Edit instructions" : "Image prompt"
        let example = editing ? "Make the sky pink" : "A silver moon"
        let shape = RoundedRectangle(cornerRadius: Space.md, style: .continuous)
        return VStack(alignment: .leading, spacing: Space.sm) {
            Text(title).font(.headline).fixedSize(horizontal: false, vertical: true).accessibilityHidden(true)
            ZStack(alignment: .topLeading) {
                if prompt.isEmpty {
                    Text(example).font(.body).foregroundStyle(Ink.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
                // A separate wrapping hint prevents SwiftUI from clipping the
                // placeholder to a single line at accessibility text sizes.
                TextField("", text: $draft.prompt, axis: .vertical)
                    .font(.body).textFieldStyle(.plain)
                    .lineLimit((type.isAccessibilitySize ? 2 : 3)...8)
                    .focused($focused, equals: .prompt)
                    .accessibilityLabel(title)
                    .accessibilityHint("For example, " + example)
                    .accessibilityIdentifier("image-prompt")
                    .disabled(session.busy)
            }
            .padding(Space.md)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(Ink.canvas.opacity(0.65), in: shape)
            .overlay {
                shape.strokeBorder(focused == .prompt ? Ink.focusRing : Ink.line, lineWidth: focused == .prompt ? 1.5 : 0.8)
                    .allowsHitTesting(false)
            }
        }
    }

    private var stylePicker: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            optionMenu("Style", draft.style?.rawValue ?? "No preset") {
                Picker("Style", selection: $draft.style) {
                    Text("No preset").tag(nil as ImageStudioStyle?)
                    ForEach(ImageStudioStyle.allCases, id: \.self) { value in
                        Text(value.rawValue).tag(Optional(value))
                    }
                }
            }
            .accessibilityIdentifier("image-style")
            if let style = draft.style {
                Text("Added to your prompt").font(.caption.weight(.semibold)).foregroundStyle(Ink.muted)
                Text(style.instruction).font(.footnote).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func settings(modelTitle: String) -> some View {
        let title = provider == nil ? (styleInSettings ? "Style and output" : "Output settings") : "Image settings"
        let aspect = draft.aspect == .automatic ? "Auto size" : draft.aspect.rawValue
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                focused = nil
                withAnimation(motion.reduced ? nil : motion.selection) { optionsOpen.toggle() }
            } label: {
                HStack(spacing: Space.sm) {
                    if !type.isAccessibilitySize {
                        Image(systemName: "slider.horizontal.3").foregroundStyle(Ink.muted).accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text(title).font(.body.weight(.semibold)).foregroundStyle(Ink.paper)
                        if let provider {
                            Text(provider.name + " · " + modelTitle + " · " + aspect)
                                .font(.subheadline).foregroundStyle(Ink.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        } else if draft.aspect != .automatic || draft.quality != .automatic {
                            Text(aspect + (draft.quality == .automatic ? "" : " · " + draft.quality.rawValue.uppercased()))
                                .font(.subheadline).foregroundStyle(Ink.muted)
                        }
                    }
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Ink.muted)
                        .rotationEffect(.degrees(optionsOpen ? 180 : 0))
                        .accessibilityHidden(true)
                }
                .padding(.vertical, Space.xs)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(Press())
            .accessibilityIdentifier("image-settings")
            .accessibilityHint(optionsOpen ? "Collapses image settings" : "Expands image settings")

            if optionsOpen {
                VStack(alignment: .leading, spacing: Space.sm) {
                    Divider().overlay(Ink.line)
                    if provider != nil {
                        optionMenu("Provider", provider?.name ?? "Choose provider") {
                            Picker("Provider", selection: providerSelection) {
                                Text("Choose provider").tag("")
                                ForEach(studio.library.providers) { Text($0.name).tag($0.id.uuidString) }
                            }
                        }
                        .accessibilityIdentifier("image-provider")
                    }
                    if let provider {
                        Button { focused = nil; choosingModel = true } label: {
                            ImageStudioFact(title: "Model", value: modelTitle, disclosure: true)
                                .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(Press())
                        .accessibilityLabel("Image model").accessibilityValue(modelTitle)
                        .accessibilityIdentifier("image-model")
                        if studio.scanning.contains(provider.id) {
                            Text("Checking available models…").font(.footnote).foregroundStyle(Ink.muted)
                        }
                    }
                    if styleInSettings { stylePicker }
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
                    ImageStudioNoticeToggle()
                    Text("Only the selected provider receives your prompt and edit image.")
                        .font(.footnote).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                }.padding(.top, Space.sm)
            }
        }
    }

    private func optionMenu<Content: View>(_ label: String, _ value: String, @ViewBuilder content: @escaping () -> Content) -> some View {
        Menu { content() } label: {
            ImageStudioFact(title: label, value: value, disclosure: true).frame(minHeight: 44).contentShape(Rectangle())
        }.accessibilityLabel(label).accessibilityValue(value)
    }

    @ViewBuilder private func primaryAction(_ recipe: ImageStudioRecipe) -> some View {
        if !session.ready {
            if session.error != nil {
                Button { Task { await session.reload(gallery) } } label: {
                    ImageStudioActionFace(title: "Retry gallery", symbol: "arrow.clockwise", primary: true)
                }.buttonStyle(Press())
            } else {
                LoadingPlaceholder(radius: Space.lg).frame(height: 48)
            }
        } else if needsConnection {
            Button { focused = nil; studio.tab = .providers } label: {
                ImageStudioActionFace(title: "Connect image provider", symbol: "plus.circle", primary: true)
            }
            .buttonStyle(Press())
            .accessibilityHint("Opens Providers. Your image draft stays here.")
            .accessibilityIdentifier("image-connect")
        } else if let provider {
            if !ImageStudioRecipe.validModel(recipe.model) {
                Button { focused = nil; choosingModel = true } label: {
                    ImageStudioActionFace(title: "Choose image model", symbol: "photo.stack", primary: true)
                }
                .buttonStyle(Press())
                .accessibilityIdentifier("image-choose-model")
            } else if !editing || editPNG != nil {
                submitAction(recipe, provider: provider)
            }
        } else {
            Menu {
                ForEach(studio.library.providers) { option in
                    Button(option.name) {
                        focused = nil
                        providerSelection.wrappedValue = option.id.uuidString
                    }
                }
            } label: {
                ImageStudioActionFace(title: "Choose provider", symbol: "chevron.up.chevron.down", primary: true)
            }
            .accessibilityIdentifier("image-choose-provider")
            .accessibilityHint("Selects a saved connection without sending your prompt.")
        }
    }

    private func submitAction(_ recipe: ImageStudioRecipe, provider: Provider) -> some View {
        let key = RenderSelection(providerID: provider.id, base: provider.base, recipe: recipe,
                                  editing: editing, sourceRevision: sourceRevision, parentID: parentID)
        let retry = session.error != nil && submitted == key
        let title = retry ? "Retry request" : (editing ? "Apply changes" : "Generate image")
        let valid = (try? recipe.validate()) != nil
        return VStack(alignment: .leading, spacing: Space.sm) {
            if !valid {
                Text(recipe.prompt.isEmpty ? "Enter a prompt to continue." : "Shorten the prompt to 32 KB or less, including the style preset.")
                    .font(.footnote).foregroundStyle(recipe.prompt.isEmpty ? Ink.muted : Ink.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                focused = nil
                if retry { confirmingRetry = true } else { send(key) }
            } label: {
                ImageStudioActionFace(title: title, symbol: retry ? "arrow.clockwise" : (editing ? "photo" : "sparkles"), primary: true)
            }
            .buttonStyle(Press())
            .disabled(!valid)
            .accessibilityIdentifier("image-submit")
            .confirmationDialog("Send the image request again?", isPresented: $confirmingRetry, titleVisibility: .visible) {
                Button("Retry request") {
                    guard submitted == key, session.error != nil else { return }
                    send(key)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This sends another request to \(provider.host). The provider may charge for both attempts.")
            }
        }
    }

    private func send(_ request: RenderSelection) {
        guard !session.busy, session.ready, phase == .active, !studio.locked,
              studio.tab == .images, provider?.id == request.providerID, provider?.base == request.base,
              editing == request.editing, !editing || editPNG != nil, sourceRevision == request.sourceRevision,
              parentID == request.parentID, currentRecipe == request.recipe else { return }
        submitted = request
        session.start(studio: studio, providerID: request.providerID, recipe: request.recipe,
                      editPNG: editing ? editPNG : nil, gallery: gallery, parentID: request.parentID)
    }

    @ViewBuilder private func requestControls(recipe: ImageStudioRecipe) -> some View {
        if session.busy {
            let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.sm))
                                          : AnyLayout(HStackLayout(spacing: Space.sm))
            layout {
                ImageStudioDevelopingPrint(editing: editing).revealItem()
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(session.status).font(.subheadline.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.opacity).animation(motion.feedback, value: session.status)
                    if let start = session.startedAt {
                        Text(start, style: .timer).font(.footnote.monospacedDigit()).foregroundStyle(Ink.muted)
                            .accessibilityIdentifier("image-elapsed")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button("Stop") { session.cancel() }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Ink.warning)
                    .frame(minWidth: 48, minHeight: 44)
                    .accessibilityIdentifier("image-stop")
                    .layoutPriority(1)
            }
        } else {
            if let error = session.error {
                ImageStudioMessage(symbol: "exclamationmark.circle", text: error, tint: Ink.warning)
            }
            primaryAction(recipe)
            if !session.status.isEmpty {
                if let item = session.items.first, item.id == session.savedPrintID {
                    HStack(spacing: 10) {
                        ImageStudioPicture(item: item, gallery: gallery, thumbnail: true, crops: true, revealOnLoad: true)
                            .frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 12))
                            .accessibilityHidden(true)
                        ImageStudioMessage(symbol: "checkmark.circle.fill", text: session.status, tint: Ink.success)
                    }
                } else { ImageStudioMessage(symbol: "info.circle", text: session.status) }
            }
        }
    }

    private var editInput: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let editPreview {
                Image(editPreview, scale: 1, label: Text("Selected edit image"))
                    .resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 180)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.sm)) : AnyLayout(HStackLayout(spacing: Space.sm))
            layout {
                let pickerTitle = source == nil ? "Choose a photo" : "Change photo"
                let chooseFirst = editPNG == nil && provider != nil && session.ready && ImageStudioRecipe.validModel(currentRecipe.model)
                PhotosPicker(selection: $pickedEditImage, matching: .images, preferredItemEncoding: .compatible) {
                    ImageStudioActionFace(title: pickerTitle, symbol: "photo", primary: chooseFirst)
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
                HStack(spacing: Space.sm) {
                    LoadingPlaceholder().frame(width: 48, height: 48)
                    Text("Preparing image…").font(.footnote).foregroundStyle(Ink.muted)
                }
            }
            if let pickingError { ImageStudioMessage(symbol: "exclamationmark.circle", text: pickingError, tint: Ink.warning) }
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
        draft.style = forEdit ? nil : item.recipe.style
        draft.variationID = forEdit ? nil : item.id
        draft.prompt = forEdit ? "" : item.recipe.prompt; draft.editing = forEdit; choose(forEdit ? .gallery(item.id) : nil)
        returnToPrompt = true
    }
}

@MainActor private struct ImageStudioShelf: View {
    @ObservedObject var session: ImageStudioSession
    let gallery: ImageStudioGallery
    @Binding var selectedPrint: ImageStudioItem?
    @Environment(\.dynamicTypeSize) private var type
    @State private var showingTree = false
    @State private var filter = ImageStudioFilter()
    @State private var comparing = false
    @State private var first: ImageStudioItem?
    @State private var pair: ImageStudioPair?

    var body: some View {
        let results = filter.matches(in: session.items)
        let header = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.sm))
                                              : AnyLayout(HStackLayout(spacing: Space.sm))
        VStack(alignment: .leading, spacing: Space.md) {
            header {
                HStack(spacing: Space.sm) {
                    Text("Saved")
                        .font(.title3.weight(.semibold)).tracking(-0.4)
                        .foregroundStyle(Ink.paper)
                        .accessibilityAddTraits(.isHeader)
                    if !session.items.isEmpty {
                        Text(results.count.formatted())
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(Ink.muted)
                            .accessibilityLabel("\(results.count) saved images")
                    }
                }
                if !type.isAccessibilitySize { Spacer(minLength: 0) }
                if session.items.count >= 2 {
                    Button {
                        comparing.toggle()
                        first = nil
                    } label: {
                        Label(comparing ? "Cancel" : "Compare", systemImage: comparing ? "xmark" : "rectangle.split.2x1")
                            .font(.subheadline.weight(.medium)).frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("image-compare")
                }
            }

            if !session.items.isEmpty {
                ImageStudioSearch(filter: $filter)
                if type.isAccessibilitySize {
                    galleryPicker.pickerStyle(.menu).frame(minHeight: 44)
                } else {
                    galleryPicker.pickerStyle(.segmented)
                }
                if comparing {
                    HStack(spacing: 10) {
                        if let first {
                            ImageStudioPicture(item: first, gallery: gallery, thumbnail: true, crops: true)
                                .frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 8))
                            Text("Choose another image to compare.")
                            Spacer(minLength: 0)
                            Button { self.first = nil } label: {
                                Image(systemName: "xmark.circle").frame(width: 44, height: 44)
                            }.accessibilityLabel("Clear first image")
                        } else {
                            Text("Choose two images to compare.")
                        }
                    }.font(.subheadline).foregroundStyle(Ink.muted)
                }
                if results.isEmpty {
                    ContentUnavailableView {
                        Label("No matching images", systemImage: "magnifyingglass")
                    } description: {
                        Text("Try another prompt, model or date.")
                    } actions: {
                        Button("Clear filters") { filter = ImageStudioFilter() }
                    }
                } else if showingTree {
                    versionTree(results)
                } else {
                    galleryGrid(results)
                }
            } else if session.ready {
                Text("New images will be saved here on this iPhone.")
                    .font(.subheadline).foregroundStyle(Ink.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else if session.error != nil {
                ImageStudioMessage(symbol: "lock", text: "Gallery unavailable.", tint: Ink.warning)
            } else {
                LazyVGrid(columns: galleryColumns, alignment: .leading, spacing: Space.sm) {
                    ForEach(0..<(type >= .xxxLarge ? 1 : 2), id: \.self) { _ in
                        LoadingPlaceholder(radius: 16).aspectRatio(1, contentMode: .fit)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Loading saved images")
            }
        }
        .sheet(item: $pair) { ImageStudioComparison(pair: $0, gallery: gallery) }
    }

    private func select(_ item: ImageStudioItem) {
        guard comparing else { selectedPrint = item; return }
        guard let first else { self.first = item; return }
        self.first = nil
        guard let choice = ImageStudioPair(first, item) else { return }
        pair = choice
        comparing = false
    }

    @ViewBuilder private func checkmark(for item: ImageStudioItem) -> some View {
        if comparing {
            Image(systemName: first?.id == item.id ? "checkmark.circle.fill" : "circle")
                .font(.title2).foregroundStyle(Ink.paper)
                .background(Ink.canvas.opacity(0.72), in: Circle()).padding(8)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    private var galleryPicker: some View {
        Picker("Gallery layout", selection: $showingTree) {
            Text("Grid").tag(false)
            Text("Version tree").tag(true)
        }
    }

    private var galleryColumns: [GridItem] {
        type >= .xxxLarge
            ? [GridItem(.flexible())]
            : [GridItem(.adaptive(minimum: 152), spacing: Space.sm)]
    }

    private func galleryGrid(_ results: [ImageStudioItem]) -> some View {
        LazyVGrid(columns: galleryColumns, alignment: .leading, spacing: Space.sm) {
            ForEach(results) { item in galleryCard(item) }
        }
    }

    private func versionTree(_ results: [ImageStudioItem]) -> some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            ForEach(ImageStudioTree.rows(results)) { row in
                Button { select(row.item) } label: {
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
                            Text(verbatim: modelCaption(row.item)).font(.caption).foregroundStyle(Ink.muted).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        checkmark(for: row.item)
                    }.padding(8).background(Ink.raised, in: RoundedRectangle(cornerRadius: 12))
                }.buttonStyle(Press()).padding(.leading, CGFloat(min(5, row.depth)) * 12)
                    .disabled(session.busy && !comparing)
                    .accessibilityAddTraits(first?.id == row.id ? .isSelected : [])
                    .accessibilityHint(comparing ? "Selects for comparison" : "Opens the saved image")
            }
        }
    }

    private func modelCaption(_ item: ImageStudioItem) -> String {
        let model = ModelName.display(item.recipe.model)
        return item.recipe.style.map { $0.rawValue + " · " + model } ?? model
    }

    private func galleryCard(_ item: ImageStudioItem) -> some View {
        Button { select(item) } label: {
            VStack(alignment: .leading, spacing: 0) {
                Rectangle()
                    .fill(Ink.canvas)
                    .aspectRatio(1.0, contentMode: .fit)
                    .overlay {
                        ImageStudioPicture(item: item, gallery: gallery, thumbnail: true, crops: true)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                    .clipped()
                    .overlay(alignment: .topTrailing) { checkmark(for: item) }
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(verbatim: item.recipe.prompt)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Ink.paper)
                        .lineLimit(type.isAccessibilitySize ? nil : 2)
                    Text(verbatim: modelCaption(item)).font(.caption).foregroundStyle(Ink.muted)
                        .lineLimit(type.isAccessibilitySize ? nil : 1)
                    Text(item.date, format: .dateTime.month(.abbreviated).day().hour().minute())
                        .font(.caption)
                        .foregroundStyle(Ink.muted)
                }
                .padding(Space.md)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .panel(Ink.surface, radius: 16)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(Press())
        .disabled(session.busy && !comparing)
        .accessibilityAddTraits(first?.id == item.id ? .isSelected : [])
        .accessibilityLabel(Text(verbatim: item.recipe.prompt))
        .accessibilityValue(modelCaption(item) + ", " + item.date.formatted())
        .accessibilityHint(comparing ? "Selects for comparison" : "Opens the saved image")
    }
}

struct ImageStudioPicture: View {
    let item: ImageStudioItem
    let gallery: ImageStudioGallery
    let thumbnail: Bool
    var crops = false
    var revealOnLoad = false
    @AppMotion private var motion
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image {
                Image(image, scale: 1, label: Text("Saved image")).resizable().aspectRatio(contentMode: crops ? .fill : .fit)
                    .transition(revealOnLoad ? motion.attachment : .identity)
            }
            else if failed { Label("Preview unavailable", systemImage: "photo").font(.caption).foregroundStyle(Ink.muted).padding(8) }
            else {
                ZStack {
                    if thumbnail { LoadingPlaceholder().accessibilityHidden(true) }
                    else { ImageStudioWorkingMark() }
                }.accessibilityElement(children: .ignore).accessibilityLabel("Loading image")
            }
        }.task(id: item.id) {
            image = nil; failed = false
            do {
                let result = try await gallery.preview(item.id, thumbnail: thumbnail)
                try Task.checkCancellation()
                withAnimation(revealOnLoad ? motion.arrival : nil) { image = result }
            }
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
                    Text(verbatim: item.recipe.renderedPrompt).font(.body).textSelection(.enabled)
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
            if let attachmentError { ImageStudioMessage(symbol: "exclamationmark.circle", text: attachmentError, tint: Ink.warning) }
            if let error = session.error { ImageStudioMessage(symbol: "exclamationmark.circle", text: error, tint: Ink.warning) }
        }.disabled(attaching != nil)
    }

    private var recipeDetails: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Details").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 2) {
                ImageStudioFact(title: "Provider", value: item.providerName)
                ImageStudioFact(title: "Model", value: item.recipe.model)
                ImageStudioFact(title: "Action", value: item.actionName)
                if let style = item.recipe.style { ImageStudioFact(title: "Style", value: style.rawValue) }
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
