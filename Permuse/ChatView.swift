import SwiftUI

struct ChatView: View {
    var drawerObscuresChat = false
    let showDrawer: () -> Void
    @EnvironmentObject private var studio: Studio
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.scenePhase) private var scenePhase
    @AppMotion private var motion
    @FocusState private var composing: Bool
    @State private var editingDraft = false
    @State private var toolsSheet = false
    @State private var temporaryChat: TemporarySession?
    @State private var branching: Entry?
    @State private var renameThreadID: UUID?
    @State private var renameDraft = ""
    @State private var deleteThreadID: UUID?
    @State private var jumpTo: UUID?
    @State private var readingSheet: ReadingSheet?
    @StateObject private var markStore = ReadingMarkStore()
    @State private var routeSheet = false
    @AppStorage("chat.shortcuts") private var shortcuts = ComposerShortcut.standard
    @AppStorage("chat.undoSend") private var undoSend = true
    @AppStorage("chat.hasOpenedPreview") private var hasOpenedPreview = false
    @State private var pendingSend: PendingChatSend?
    @State private var queueAfter: UUID?
    @State private var showingQueue = false
    @State private var sentReply: UUID?
    @State private var launchedPrompt: UUID?
    @State private var stops = 0
    @ReadingPreferences private var readingStyle
    @AppStorage("chat.readingSize") private var readingSizeRaw = ChatReadingSize.standard.rawValue
    @AppStorage("chat.longPressAction") private var longPressActionRaw = ChatLongPressAction.menu.rawValue
    @StateObject private var reader = ReplyReader()
    #if DEBUG
    @State private var photoFixtureInstalled = false
    #endif

    private var readingSize: ChatReadingSize { ChatReadingSize(rawValue: readingSizeRaw) ?? .standard }
    private var longPressAction: ChatLongPressAction { ChatLongPressAction(rawValue: longPressActionRaw) ?? .menu }
    private var transcriptVisible: Bool {
        scenePhase == .active && studio.tab == .chat && !drawerObscuresChat && !studio.locked &&
        readingSheet == nil && !toolsSheet && !showingQueue && !editingDraft && temporaryChat == nil && !routeSheet && branching == nil && renameThreadID == nil && deleteThreadID == nil &&
        studio.assistantSheet == nil && !studio.showDraftSwitchConfirmation && studio.notice == nil
    }

    init(drawerObscuresChat: Bool = false, showDrawer: @escaping () -> Void) {
        self.drawerObscuresChat = drawerObscuresChat
        self.showDrawer = showDrawer
    }

    var body: some View {
        VStack(spacing: 0) {
            if !compactEditing { header.disabled(pendingSend != nil).simultaneousGesture(dismissKeyboard) }
            if let thread = studio.thread {
                ChatTranscript(thread: thread, isVisible: transcriptVisible, searchTarget: $jumpTo, sentReply: sentReply,
                               launchedPrompt: launchedPrompt,
                               readingSheet: $readingSheet, markStore: markStore, style: readingStyle,
                               read: { reader.read($0) }, branch: { branching = $0 }, quote: { entry in
                                   if studio.quote(entry.id, in: thread.id) { composing = true }
                               }, reply: {
                                   composing = true
                               }, longPressAction: longPressAction, continueReply: { entry in
                                   if studio.prepareContinuation(entry.id, in: thread.id) { composing = true }
                               }, retry: { entryID in
                                   guard studio.thread?.id == thread.id, studio.retry(entryID) else { return }
                                   replyStarted(retry: true)
                               })
                    .environment(\.chatReadingSize, readingSize)
                    .disabled(pendingSend != nil)
                    .allowsHitTesting(pendingSend == nil)
                    .simultaneousGesture(dismissKeyboard)
                    .id(thread.id)
            } else { welcome.simultaneousGesture(dismissKeyboard).disabled(pendingSend != nil) }
            composer
                .sheet(isPresented: $showingQueue) {
                    if let thread = studio.thread {
                        FollowUpQueue(threadID: thread.id).environmentObject(studio)
                    }
                }
                .onChange(of: studio.working) { _, current in
                    if current == nil { advanceQueue() }
                }
                .onChange(of: transcriptVisible) { _, visible in if !visible { pauseSending() } }
                .onDisappear { pauseSending() }
        }
        .environment(\.motionSurfaceVisible, transcriptVisible)
        .preference(key: ChatEditorFocus.self, value: composing)
        .task(id: launchedPrompt) {
            guard launchedPrompt != nil else { return }
            do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
            launchedPrompt = nil
        }
        .canvas()
        #if DEBUG
        .onAppear {
            if !photoFixtureInstalled { photoFixtureInstalled = true; ChatPhotoUITestFixture.install(in: studio) }
        }
        #endif
        .accessibilityHidden(toolsSheet || temporaryChat != nil || readingSheet != nil)
        .sheet(item: $readingSheet) { destination in
            if let thread = studio.thread, !studio.locked {
                readingDestination(destination, in: thread)
                    .environmentObject(studio)
                    .privacySensitive()
            }
        }
        .onChange(of: readingSheet) { _, sheet in
            if sheet != nil { composing = false; reader.stop() }
        }
        .onChange(of: studio.locked) { _, locked in if locked { readingSheet = nil } }
        .onChange(of: studio.privacyEpoch) { _, _ in readingSheet = nil; deleteThreadID = nil; pauseSending() }
        .sheet(isPresented: $toolsSheet, onDismiss: {
            if let item = studio.pendingToolFromChat { studio.pendingToolFromChat = nil; studio.showAssistant(item) }
            studio.runDeferredSheetAction()
        }) { ConversationTools { jumpTo = $0 }.environmentObject(studio).presentationDragIndicator(.visible) }
        .fullScreenCover(item: $temporaryChat) { session in
            NavigationStack { TemporaryRoom(studio: session.studio) { temporaryChat = nil } }
        }
        .sheet(item: $studio.offlineRequest) { OfflineResultView(request: $0).environmentObject(studio) }
        .fullScreenCover(isPresented: $editingDraft) { LongComposer().environmentObject(studio) }
        .sheet(item: $branching, onDismiss: { studio.runDeferredSheetAction() }) { BranchPicker(entry: $0).environmentObject(studio).presentationDragIndicator(.visible) }
        .sheet(isPresented: $routeSheet, onDismiss: { studio.runDeferredSheetAction() }) { RouteSheet().environmentObject(studio).presentationDragIndicator(.visible) }
        .alert("Rename conversation", isPresented: Binding(get: { renameThreadID != nil }, set: { if !$0 { renameThreadID = nil } }),
               presenting: renameThreadID) { id in
            TextField("Conversation name", text: $renameDraft)
            Button("Cancel", role: .cancel) {}
            Button("Save") { studio.rename(id, to: renameDraft) }
                .disabled(!(1...100).contains(renameDraft.trimmingCharacters(in: .whitespacesAndNewlines).count))
        } message: { _ in
            Text("Use a name of up to 100 characters.")
        }
        .confirmationDialog("Delete this conversation?",
                            isPresented: Binding(get: { deleteThreadID != nil }, set: { if !$0 { deleteThreadID = nil } }),
                            titleVisibility: .visible, presenting: deleteThreadID) { id in
            Button("Delete conversation", role: .destructive) {
                if studio.moveToRecentlyDeleted(id) {
                    reader.stop()
                    pauseSending()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Move to Recently Deleted. It stays on this phone until you restore or permanently delete it.")
        }
        .sensoryFeedback(.impact(weight: .light), trigger: sentReply)
        .sensoryFeedback(.selection, trigger: stops)
        .onChange(of: studio.library.lastThread) { _, _ in reader.stop(); renameThreadID = nil; deleteThreadID = nil; readingSheet = nil; pauseSending() }
        .onChange(of: studio.assistantSheet) { _, sheet in if sheet == .voice { reader.stop() } }
        .onChange(of: drawerObscuresChat) { _, open in if open { composing = false } }
        .onChange(of: scenePhase) { _, phase in if phase != .active { reader.stop() } }
        .onDisappear { reader.stop() }
    }

    private var dismissKeyboard: some Gesture {
        TapGesture().onEnded { if composing { composing = false } }
    }

    @ViewBuilder private func readingDestination(_ destination: ReadingSheet, in thread: ChatThread) -> some View {
        switch destination {
        case .timeline:
            ReadingTimeline(thread: thread, milestones: markStore.marks.milestones[thread.id] ?? []) { jumpTo = $0 }
        case .ratings:
            ModelRatings(store: markStore)
        case .image(let id):
            if let entry = thread.messages.first(where: { $0.id == id && $0.role == .assistant && $0.state != .writing }) {
                ReadingImagePreview(text: entry.text)
            }
        case .aside(let id):
            if let entry = thread.messages.first(where: { $0.id == id }) {
                ReadingAside(sourceID: thread.id, text: entry.text)
            }
        }
    }

    private var header: some View {
        GlassGroup {
            HStack(spacing: Space.sm) {
                if drawerObscuresChat {
                    burgerButton.accessibilityHidden(true)
                } else {
                    Button { composing = false; showDrawer() } label: { burgerButton }
                        .accessibilityLabel("Open sidebar").accessibilityIdentifier("sidebar")
                }

                if let thread = studio.thread {
                    conversationTitle(thread)
                    HStack(spacing: 0) {
                        conversationMenu(thread)
                        Rectangle().fill(Ink.line).frame(width: 1, height: 18)
                            .accessibilityHidden(true)
                        Button { composing = false; studio.requestNewChat() } label: {
                            ComposerGlyph(name: "square.and.pencil", iconSize: 19)
                        }
                        .accessibilityLabel("New conversation").accessibilityIdentifier("newChat")
                    }
                    .padding(.horizontal, 2).floatingCapsule()
                } else {
                    Spacer(minLength: 0)
                    Text("Permuse").font(.headline).tracking(-0.4)
                        .lineLimit(1).minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    Button { composing = false; temporaryChat = TemporarySession(parent: studio) } label: {
                        glassCircleIcon("theatermasks")
                    }
                    .accessibilityLabel("Start temporary chat").accessibilityIdentifier("temporary-chat")
                }
            }
        }
        .buttonStyle(Press()).foregroundStyle(Ink.paper)
        .frame(maxWidth: 680)
        .padding(.horizontal, 16)
        .padding(.vertical, heightClass == .compact ? 2 : 7)
    }

    private func conversationTitle(_ thread: ChatThread) -> some View {
        Button { composing = false; routeSheet = true } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: thread.title)
                    .font(.body.weight(.semibold)).tracking(-0.2).lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: Space.xs) {
                    Text(verbatim: ModelName.display(thread.route.model)).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                }.font(.caption.weight(.medium)).foregroundStyle(Ink.muted)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
        .accessibilityLabel("\(thread.title), provider and model, \(routeTitle)")
        .accessibilityIdentifier("route")
        .contextMenu { quickModels }
    }

    @ViewBuilder private var quickModels: some View {
        if studio.library.providers.contains(where: { !($0.favorites ?? []).isEmpty }) {
            Section(studio.thread == nil ? "Favorite models" : "Copy draft to a new chat") {
                FavoriteModelActions()
            }
        }
        Button(studio.thread == nil ? "All models" : "Conversation route", systemImage: "list.bullet") { chooseRoute() }
    }

    private func conversationMenu(_ thread: ChatThread) -> some View {
        Menu {
            Button("Rename conversation", systemImage: "pencil") {
                composing = false
                renameDraft = thread.title
                renameThreadID = thread.id
            }
            Button("Conversation timeline", systemImage: "list.number") { readingSheet = .timeline }
                .disabled(thread.messages.isEmpty)
            if !studio.ephemeral {
                Button("Model ratings", systemImage: "chart.bar") { readingSheet = .ratings }
            }
            Picker("Long-press action", selection: $longPressActionRaw) {
                ForEach(ChatLongPressAction.allCases) { action in
                    Label(action.title, systemImage: action.symbol).tag(action.rawValue)
                }
            }.pickerStyle(.menu)
            if !studio.ephemeral {
                Divider()
                Button("Delete chat", systemImage: "trash", role: .destructive) {
                    composing = false
                    deleteThreadID = thread.id
                }
                .disabled(!studio.canManageConversations || studio.working != nil)
                .accessibilityIdentifier("chat-delete")
            }
        } label: { ComposerGlyph(name: "ellipsis", iconSize: 19) }
        .buttonStyle(.plain)
        .accessibilityLabel("Conversation options, \(thread.title)")
        .accessibilityValue(activityStatus(in: thread) ?? "")
        .accessibilityHint("Rename, jump through the timeline, review ratings, choose the long-press action or delete the chat.")
        .accessibilityIdentifier("conversation-options")
    }

    private func activityStatus(in thread: ChatThread) -> String? {
        guard studio.busyHere, let entry = thread.messages.last,
              entry.role == .assistant, entry.state == .writing else { return nil }
        if studio.resolvingLiveContext { return "Checking live location and weather…" }
        if entry.text.isEmpty { return "Waiting for reply…" }
        return studio.routeProvider?.stream == true ? "Streaming response…" : "Receiving response…"
    }

    private var burgerButton: some View {
        BurgerGlyph()
            .frame(width: 44, height: 44)
            .floatingCircle()
    }

    private func glassCircleIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 16, weight: .medium))
            .frame(width: 44, height: 44)
            .floatingCircle()
    }

    private var effortButton: some View {
        let selected = studio.reasoningEffort?.title ?? "Auto"
        return Menu {
            Picker("Reasoning effort", selection: Binding(get: { studio.reasoningEffort }, set: { studio.setEffort($0) })) {
                Text("Auto").tag(nil as ReasoningEffort?)
                ForEach(ReasoningEffort.allCases, id: \.self) { level in Text(level.title).tag(Optional(level)) }
            }
        } label: {
            ComposerGlyph(name: "slider.horizontal.3", marked: studio.reasoningEffort != nil)
        }
        .accessibilityLabel("Reasoning effort")
        .accessibilityValue(selected)
        .accessibilityIdentifier("reasoning-effort")
        .disabled(studio.locked)
        .accessibilityHint("Choose a level for this chat. Auto uses the provider’s default.")
    }

    private var welcome: some View {
        GeometryReader { viewport in
            let compact = viewport.size.height < 270
            let drafting = composing || !studio.composerText.isEmpty
            let photos = !studio.draftPhotos.isEmpty
            ScrollView {
                VStack(spacing: compact || drafting ? Space.sm : Space.md) {
                    if !compact || (heightClass != .compact && viewport.size.height >= 148 && !type.isAccessibilitySize && !photos) {
                        PermuseEmblem(width: drafting || photos ? 132 : (viewport.size.height > 400 ? 204 : 144),
                                      active: transcriptVisible, composing: drafting)
                            .padding(.bottom, -Space.xs)
                    }
                    if !drafting && !compact {
                        Text(studio.draftPhotos.isEmpty ? "What’s on your mind?" : "Ask about your photos")
                            .font(.title.weight(.semibold)).tracking(-0.8)
                            .multilineTextAlignment(.center).foregroundStyle(Ink.paper)
                            .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    }
                    if compactEditing {
                        HStack(spacing: Space.md) {
                            routeButton
                            Button { composing = false; studio.tab = .library } label: {
                                Label("Library", systemImage: "books.vertical").frame(minHeight: 44)
                            }.buttonStyle(Press()).accessibilityIdentifier("compact-library")
                        }
                    } else { routeButton }
                    if studio.routeModel == nil {
                        Button("Offline tools", systemImage: "cpu") {
                            composing = false
                            studio.showAssistant(.capabilities)
                        }.font(.subheadline).foregroundStyle(Ink.muted).frame(minHeight: 44)
                    } else if !studio.draftPhotos.isEmpty && studio.composerText.isEmpty && !compact {
                        let layout = type.isAccessibilitySize
                            ? AnyLayout(VStackLayout(spacing: Space.sm))
                            : AnyLayout(HStackLayout(spacing: Space.sm))
                        layout {
                            starter("Describe", studio.draftPhotos.count == 1 ? "Describe what you see in this photo." : "Describe what you see in these photos.")
                            if studio.draftPhotos.count > 1 {
                                starter("Compare", "Compare these photos and explain the differences.")
                            } else {
                                starter("Ask model to read text", "Transcribe the text in this photo.")
                            }
                        }
                    } else if !hasOpenedPreview && drafting && !compact && !photos && heightClass != .compact {
                        Button(action: previewDraft) {
                            Label("Review what will be sent", systemImage: "doc.text")
                                .font(.footnote.weight(.medium)).foregroundStyle(Ink.muted)
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(Press())
                    }
                }
                .frame(maxWidth: 470)
                .padding(.horizontal, Space.lg).padding(.vertical, compact ? Space.sm : Space.md)
                .frame(maxWidth: .infinity, minHeight: max(0, viewport.size.height), alignment: .center)
            }
            .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
        }.contentShape(Rectangle())
    }

    private func starter(_ title: String, _ prompt: String) -> some View {
        Button {
            guard studio.composerText.isEmpty else { return }
            studio.composerText = prompt
        } label: {
            Text(title).font(.subheadline.weight(.medium))
                .padding(.horizontal, Space.md).frame(minHeight: 44).background(Ink.surface, in: Capsule())
        }.buttonStyle(Press()).accessibilityHint("Adds a question to the draft for review.")
    }

    private var routeTitle: String {
        if let t = studio.thread { return "\(studio.routeProvider?.name ?? t.route.providerName) · \(ModelName.display(t.route.model))" }
        if let p = studio.routeProvider { return "\(p.name) · \(p.selected.map(ModelName.display) ?? "Choose model")" }
        return "Choose a provider"
    }

    private func chooseRoute() {
        composing = false
        if studio.library.providers.isEmpty { studio.tab = .providers }
        else { routeSheet = true }
    }

    private var routeButton: some View {
        let empty = studio.library.providers.isEmpty
        return Button(action: chooseRoute) {
            HStack(spacing: 8) {
                Image(systemName: empty ? "plus" : "point.3.connected.trianglepath.dotted")
                    .font(.system(size: 15, weight: .medium)).accessibilityHidden(true)
                Text(empty ? "Connect a provider" : routeTitle)
                    .font(.subheadline.weight(.semibold)).multilineTextAlignment(.center).lineLimit(type.isAccessibilitySize ? nil : 2)
                if !empty {
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(Ink.muted)
                }
            }
            .foregroundStyle(empty ? Ink.canvas : Ink.paper)
            .padding(.horizontal, Space.md).padding(.vertical, Space.sm)
            .frame(minHeight: 44)
            .background {
                if empty { Capsule().fill(Ink.paper) }
                else { Color.clear.floatingCapsule(interactive: true) }
            }
        }
        .buttonStyle(Press())
        .accessibilityLabel(empty ? "Connect a provider" : "Provider and model, \(routeTitle)")
        .accessibilityIdentifier(empty ? "connectProvider" : "route")
        .contextMenu { if !empty { quickModels } }
    }

    private var usesNativeDock: Bool {
        if #available(iOS 26, *) { return !type.isAccessibilitySize }
        return false
    }

    private var compactEditing: Bool { composing && heightClass == .compact }

    private var composer: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            if let pendingSend {
                UndoSendBar(pending: pendingSend, undo: { pauseSending(); composing = true },
                            commit: { commit(pendingSend) })
            } else {
                if !compactEditing { composerContext }
                if !studio.followUps.isEmpty || studio.canEnqueue { queueControls }
                messagePanel
            }
        }
        .buttonStyle(Press())
        .bottomPillWidth(nativeDock: usesNativeDock)
        .padding(.top, 4)
        .padding(.bottom, Space.sm)
    }

    private func previewDraft() {
        guard !studio.locked, !studio.busyHere else { return }
        composing = false
        hasOpenedPreview = true
        studio.showAssistant(.preview)
    }

    private var messagePanel: some View {
        let actions = visibleShortcuts
        let leftCount = 1 + (compactEditing ? actions.count : max(0, actions.count - 1))
        let rightCount = compactEditing || !actions.isEmpty ? 2 : 1
        let replying = studio.busyHere && readingStyle.streamingEffects
        return ComposerPanel(focused: composing, busy: transcriptVisible && (replying || !studio.pendingPhotoImports.isEmpty),
                             actionSpacing: 0, editorTrailingInset: 3) {
            HStack(alignment: .top, spacing: 0) {
                ChatDraftEditor(text: $studio.composerText, focused: $composing, placeholder: placeholder)
                    .focusedValue(\.permuseSendMessage, composing && (studio.canSend || studio.canRunOffline || studio.composerCommand != nil) ? send : nil)
                if heightClass != .compact { ChatContextMeter(openPreview: previewDraft) }
            }
        } actions: {
            Button { composing = false; toolsSheet = true } label: {
                ComposerGlyph(name: studio.inboxHasItems ? "tray.full.fill" : "plus")
            }
            .accessibilityLabel("Chat tools").accessibilityValue(studio.inboxHasItems ? "Shared items waiting" : "")
            .accessibilityIdentifier("chat-tools")
            .environment(\.composerGlyphShift, ComposerShortcut.glyphShift(index: 0, count: leftCount))
            // Keep the last shortcut beside Send. In compact editing the
            // keyboard dismiss button takes that spot instead.
            ForEach(Array(actions.enumerated()), id: \.element) { index, item in
                let trailing = index + 1 == leftCount
                if trailing { Spacer(minLength: 8) }
                shortcut(item)
                    .environment(\.composerGlyphShift, ComposerShortcut.glyphShift(
                        index: trailing ? 0 : index + 1, count: trailing ? rightCount : leftCount))
            }
            if compactEditing || actions.isEmpty { Spacer(minLength: 8) }
            if compactEditing {
                Button { composing = false } label: { ComposerGlyph(name: "keyboard.chevron.compact.down") }
                    .accessibilityLabel("Dismiss keyboard").accessibilityIdentifier("dismiss-keyboard")
                    .environment(\.composerGlyphShift, ComposerShortcut.glyphShift(index: 0, count: rightCount))
            }
            sendControl
                .environment(\.composerGlyphShift, ComposerShortcut.glyphShift(index: rightCount - 1, count: rightCount))
        }
    }

    private var visibleShortcuts: [ComposerShortcut] {
        ComposerShortcut.visible(shortcuts).filter { action in
            if compactEditing { return action == .photos }
            return action != .effort || (studio.routeProvider != nil && studio.routeModel != nil)
        }
    }

    @ViewBuilder private func shortcut(_ item: ComposerShortcut) -> some View {
        switch item {
        case .photos:
            ChatPhotoImportButtons(inline: true)
                .overlay(alignment: .topTrailing) {
                    if compactEditing, !studio.draftPhotos.isEmpty {
                        Text("\(studio.draftPhotos.count)").font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Ink.canvas).frame(width: 16, height: 16)
                            .background(Ink.paper, in: Circle()).allowsHitTesting(false)
                    }
                }
        case .effort: effortButton
        case .voice: secondaryAction
        case .favorites:
            Menu { quickModels } label: { ComposerGlyph(name: "star") }
                .accessibilityLabel("Favorite models").accessibilityIdentifier("quick-favorites")
        }
    }

    private var placeholder: LocalizedStringKey {
        switch studio.draftPhotos.count {
        case 0: return "Message Permuse"
        case 1: return "Ask about this photo"
        default: return "Ask about these photos"
        }
    }

    @ViewBuilder private var composerContext: some View {
        if reader.active != nil {
            Button { reader.stop() } label: {
                Label("Stop reading aloud", systemImage: "stop.circle")
                    .font(.subheadline).padding(.horizontal, 14).frame(minHeight: 44).floatingCapsule()
            }
        }
        if studio.thread != nil && studio.routeProvider == nil {
            Text("Provider removed. Start a new conversation to use another provider.")
                .font(.footnote).foregroundStyle(Ink.muted).padding(.horizontal, 8)
        }
        if let id = studio.working, !studio.busyHere {
            Button("View active reply") { composing = false; studio.requestOpen(id) }
                .font(.subheadline).frame(minHeight: 44).padding(.horizontal, 8)
        }
        if let file = studio.uploadDraft {
            attachment(file.name, icon: "doc", removal: "Remove original file") { studio.uploadDraft = nil }
        }
        DraftPhotoStrip(photos: $studio.draftPhotos)
        PhotoRouteHint(selectRoute: chooseRoute)
    }

    @ViewBuilder private var secondaryAction: some View {
        if !composing && !studio.busyHere && studio.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            studio.draftPhotos.isEmpty && studio.uploadDraft == nil && studio.pendingPhotoImports.isEmpty {
            Button { composing = false; reader.stop(); studio.assistantSheet = .voice } label: {
                ComposerGlyph(name: "waveform")
            }
            .accessibilityLabel("Voice conversation").accessibilityIdentifier("open-voice")
        } else {
            Button { composing = false; editingDraft = true } label: {
                ComposerGlyph(name: "arrow.up.left.and.arrow.down.right")
            }
            .disabled(!studio.pendingPhotoImports.isEmpty)
            .accessibilityLabel("Edit draft full screen").accessibilityIdentifier("expand-draft")
        }
    }

    private func attachment(_ name: String, icon: String, removal: String, remove: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Label(name, systemImage: icon).font(.footnote).lineLimit(2)
            Spacer(minLength: 2)
            Button(action: remove) {
                Image(systemName: "xmark.circle").font(.body).frame(width: 44, height: 44).contentShape(Rectangle())
            }.accessibilityLabel(removal)
        }
        .padding(.leading, 12)
        .foregroundStyle(Ink.muted)
    }

    @ViewBuilder private var sendControl: some View {
        if studio.busyHere {
            Button { if studio.busyHere { studio.stop(); stops += 1 } } label: {
                ComposerGlyph(name: "stop.fill", primary: true, pulse: launchedPrompt != nil)
            }
                .accessibilityLabel("Stop response")
                .accessibilityIdentifier("stop")
        } else if studio.offlineCommand != nil {
            Button(action: send) { ComposerGlyph(name: "cpu", primary: true) }
                .disabled(!studio.canRunOffline)
                .accessibilityLabel("Run on this iPhone")
                .accessibilityIdentifier("run-offline")
        } else if let command = studio.composerCommand {
            Button(action: send) { ComposerGlyph(name: command.destination.icon, primary: true) }
                .accessibilityLabel("Open " + command.destination.title)
                .accessibilityIdentifier("run-command")
        } else {
            Button(action: send) { ComposerGlyph(name: "arrow.up", primary: true) }
                .disabled(!studio.canSend)
                .accessibilityLabel("Send message")
                .accessibilityIdentifier("send")
        }
    }

    private func send() {
        guard pendingSend == nil else { return }
        if studio.canRunOffline { composing = false; studio.send(); return }
        if let command = studio.composerCommand {
            composing = false
            studio.runCommand(command)
            return
        }
        guard studio.canSend else { return }
        if undoSend {
            pendingSend = PendingChatSend(studio, queued: false)
            composing = false
        } else {
            studio.send()
            replyStarted()
        }
    }

    private func pauseSending() {
        pendingSend = nil
        queueAfter = nil
    }

    private func commit(_ pending: PendingChatSend) {
        guard pendingSend?.id == pending.id else { return }
        pauseSending()
        guard transcriptVisible, pending.matches(studio) else { return }
        studio.send()
        replyStarted()
        if pending.queued, studio.busyHere, !studio.followUps.isEmpty {
            queueAfter = studio.thread?.messages.last?.id
        }
    }

    private var queueControls: some View {
        HStack(spacing: 12) {
            if !studio.followUps.isEmpty {
                Button {
                    composing = false; queueAfter = nil; showingQueue = true
                } label: {
                    Label("\(studio.followUps.count) queued", systemImage: "list.bullet")
                        .frame(minHeight: 44)
                }.accessibilityIdentifier("open-queue")
            }
            Spacer(minLength: 0)
            if studio.canEnqueue {
                let automatic = (studio.followUps.isEmpty || queueAfter != nil) && studio.allowsQueueAdvance(studio.draft)
                Button(automatic ? "Queue & send next" : "Add to queue") {
                    if studio.enqueueFollowUp(), automatic { queueAfter = studio.thread?.messages.last?.id }
                }.frame(minHeight: 44).accessibilityIdentifier("enqueue")
            } else if queueAfter != nil {
                Button("Pause") { queueAfter = nil }.frame(minHeight: 44)
            } else if studio.working == nil, let next = studio.followUps.first, studio.draft.isEmpty,
                      studio.draftPhotos.isEmpty, studio.uploadDraft == nil {
                Button("Load next") { if studio.loadFollowUp(next.id) { composing = true } }.frame(minHeight: 44)
            }
        }.font(.subheadline.weight(.medium)).padding(.horizontal, 12).floating(20)
    }

    private func advanceQueue() {
        guard let expected = queueAfter else { return }
        queueAfter = nil
        guard transcriptVisible,
              let last = studio.thread?.messages.last, last.id == expected, last.state == .complete,
              let next = studio.followUps.first, studio.allowsQueueAdvance(next.text), studio.loadFollowUp(next.id) else { return }
        composing = false
        pendingSend = PendingChatSend(studio, queued: true)
    }

    private func replyStarted(retry: Bool = false) {
        if studio.busyHere, let messages = studio.thread?.messages, let reply = messages.last, reply.state == .writing {
            sentReply = reply.id; composing = false
            if !retry, !motion.reduced, let prompt = messages.dropLast().last, prompt.role == .user {
                launchedPrompt = prompt.id
            } else { launchedPrompt = nil }
        }
    }
}

private enum ReadingSheet: Hashable, Identifiable {
    case aside(UUID), image(UUID), timeline, ratings
    var id: Self { self }
}

private struct ChatTranscript: View {
    let thread: ChatThread
    let isVisible: Bool
    @Binding var searchTarget: UUID?
    let sentReply: UUID?
    let launchedPrompt: UUID?
    @Binding var readingSheet: ReadingSheet?
    @ObservedObject var markStore: ReadingMarkStore
    let style: ReadingStyle
    @State private var collapsed = Set<UUID>()
    let read: (Entry) -> Void
    let branch: (Entry) -> Void
    let quote: (Entry) -> Void
    let reply: () -> Void
    let longPressAction: ChatLongPressAction
    let continueReply: (Entry) -> Void
    let retry: (UUID) -> Void
    @EnvironmentObject private var studio: Studio
    @Environment(\.chatReadingSize) private var environmentReadingSize
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @AppMotion private var motion
    @State private var following = true
    @State private var nearEnd = false
    @State private var visibleEntry: UUID?
    @State private var trackingScroll = false
    @State private var returningToEnd = false
    @State private var measurements = ChatMeasurements()
    @State private var highlighted: UUID?
    @State private var catchUp: Task<Void, Never>?
    @GestureState private var dragging = false
    private enum Anchor: Hashable { case end }

    // Restoration and catch-up can briefly expose other rows before layout settles.
    private var readingPosition: UUID? {
        guard isVisible, !nearEnd, trackingScroll, !following || voiceOver else { return nil }
        return visibleEntry
    }

    private var viewingLatest: Bool { isVisible && nearEnd && (following || trackingScroll) }

    var body: some View {
        GeometryReader { viewport in
            ScrollViewReader { proxy in
                ScrollView {
                    pages.background {
                        GeometryReader { content in
                            Color.clear.preference(key: ChatBottomKey.self, value: ChatExtent(height: content.size.height,
                                bottom: content.frame(in: .named(thread.id)).maxY, viewport: viewport.size.height))
                        }
                    }
                }
                .background(ReadingBackground(style: style))
                .coordinateSpace(name: thread.id)
                .scrollPosition(id: $visibleEntry, anchor: .center)
                .accessibilityIdentifier("chat-transcript")
                .scrollDismissesKeyboard(.interactively)
                .simultaneousGesture(readingGesture)
                .onPreferenceChange(ChatBottomKey.self) { if let extent = $0 { observe(extent, proxy: proxy) } }
                .onAppear {
                    trackingScroll = false
                    if let target = studio.focusEntry ?? searchTarget, reveal(target, proxy: proxy) { return }
                    if let anchor = thread.scrollAnchor, thread.messages.contains(where: { $0.id == anchor }) {
                        pauseFollowing()
                        proxy.scrollTo(anchor, anchor: .center)
                    } else if !voiceOver {
                        followLatest(proxy)
                    }
                }
                .onChange(of: studio.focusEntry) { _, target in if let target { reveal(target, proxy: proxy) } }
                .onChange(of: searchTarget) { _, target in if let target { reveal(target, proxy: proxy) } }
                .onChange(of: sentReply) { _, id in
                    if let id, id == thread.messages.last?.id { followLatest(proxy) }
                }
                .onChange(of: readingPosition) { _, id in
                    if let id, id != thread.scrollAnchor, studio.library.lastThread == thread.id {
                        studio.saveScrollPosition(id, in: thread.id)
                    }
                }
                .onChange(of: viewingLatest) { _, visible in if visible { recordLatest() } }
                .onChange(of: thread.messages.last?.state) { _, state in
                    if state == .complete && viewingLatest { recordLatest() }
                }
                .onChange(of: voiceOver) { _, enabled in if enabled { pauseFollowing() } }
                .onDisappear { cancelCatchUp() }
                .task(id: highlighted) {
                    guard highlighted != nil else { return }
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                    withAnimation(motion.feedback) { highlighted = nil }
                }
                .overlay(alignment: .bottomTrailing) {
                    if !nearEnd && (!following || voiceOver) {
                        jumpButton(proxy)
                    }
                }
            }
        }
    }

    private func recordLatest() {
        guard studio.library.lastThread == thread.id else { return }
        if thread.scrollAnchor != nil { studio.clearUnread(in: thread.id) }
        else if studio.unreadCount(in: thread.id) > 0 { studio.markLatestRead(in: thread.id) }
    }

    private func jumpButton(_ proxy: ScrollViewProxy) -> some View {
        let unread = studio.unreadCount(in: thread.id)
        return Button { followLatest(proxy) } label: {
            HStack(spacing: 8) {
                if unread > 0 { Text("\(unread) new").font(.caption.weight(.semibold)).lineLimit(1) }
                Image(systemName: "arrow.down").font(.body.weight(.semibold))
            }
            .padding(.horizontal, unread > 0 ? 13 : 0)
            .frame(minWidth: 44, minHeight: 44)
            .floatingCapsule(prominent: true)
        }
        .buttonStyle(Press()).padding(10)
        .accessibilityLabel("Jump to latest message")
        .accessibilityValue(unread == 0 ? "" : (unread == 1 ? "1 new message" : "\(unread) new messages"))
        .accessibilityIdentifier("jump-to-latest")
    }

    private var pages: some View {
        VStack(spacing: 0) {
            LazyVStack(alignment: .leading, spacing: style.messageSpacing) {
                ForEach(thread.messages) { entry in row(entry).id(entry.id) }
            }.scrollTargetLayout().padding(.horizontal, 20).padding(.vertical, 16).frame(maxWidth: 640, alignment: .leading)
            Color.clear.frame(height: 1).id(Anchor.end).accessibilityHidden(true)
        }.frame(maxWidth: .infinity)
    }

    private var readingGesture: some Gesture {
        DragGesture(minimumDistance: 8)
            .updating($dragging) { value, state, _ in state = abs(value.translation.height) > abs(value.translation.width) }
            .onChanged { value in
                guard abs(value.translation.height) > abs(value.translation.width) else { return }
                trackingScroll = true
                if following { pauseFollowing() }
                returningToEnd = value.translation.height < 0
            }
            .onEnded { value in
                if returningToEnd && nearEnd && value.translation.height < 0 { following = true; returningToEnd = false }
            }
    }

    private func row(_ entry: Entry) -> some View {
        let quickAction: (() -> Void)? = longPressAction.isAvailable(for: entry) ? { perform(longPressAction, on: entry) } : nil
        return VStack(alignment: .leading, spacing: 0) {
            if collapsed.contains(entry.id) {
                Button {
                    collapsed.remove(entry.id)
                } label: {
                    Label(entry.role == .user ? "You" : ModelName.display(entry.model ?? thread.route.model), systemImage: "chevron.right")
                        .font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .accessibilityLabel(entry.role == .user ? "Expand message from you" : "Expand message from assistant")
            } else {
                MessageRow(entry: entry, model: ModelName.display(entry.model ?? thread.route.model),
                           readingSize: environmentReadingSize, style: style,
                           checkingLocation: entry.state == .writing && studio.resolvingLiveContext)
                    .equatable()
                    .modifier(SentMessageArrival(active: entry.id == launchedPrompt))
                    .accessibilityActions { messageMenu(entry) }
                    .modifier(ChatMessageLongPressModifier(quickAction: quickAction, menuItems: { messageMenu(entry) }))
                    .modifier(ReplySwipe(entry: entry, inAnswer: true))
                if entry.role == .assistant, entry.state != .writing, !entry.text.isEmpty {
                    replyActions(entry, hasMenu: quickAction != nil)
                }
                if entry.role == .assistant, entry.state == .complete, entry.versions != nil {
                    ReplyVersionControls(entry: entry)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .modifier(ReplySwipe(entry: entry, inAnswer: false))
                }
                if style.suggestions, entry.role == .assistant, entry.state == .complete,
                   entry.id == thread.messages.last?.id, studio.routeProvider != nil, !studio.excludedTurnIDs.contains(entry.id) {
                    ReadingFollowUpChips(entry: entry, threadID: thread.id, focus: reply)
                }
            }
            if entry.role == .assistant, entry.state == .failed, entry.id == thread.messages.last?.id,
               thread.messages.dropLast().last?.role == .user, studio.routeProvider != nil, studio.routeModel != nil {
                Button { retry(entry.id) } label: {
                    Label("Retry", systemImage: "arrow.clockwise")
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, Space.md)
                        .frame(minWidth: 100, minHeight: 44)
                        .background(Ink.raised, in: Capsule())
                        .contentShape(Capsule())
                }.buttonStyle(Press()).foregroundStyle(Ink.accent)
                    .padding(.top, Space.sm)
                    .accessibilityLabel("Retry")
                    .transaction { $0.disablesAnimations = true; $0.animation = nil }
                    .disabled(studio.locked || studio.working != nil || studio.preparingBrief || !studio.pendingPhotoImports.isEmpty)
                    .accessibilityHint("Resends the original message and its attachments.")
                    .accessibilityIdentifier("retry-reply")
            }
            if entry.canContinueInDraft, entry.id == thread.messages.last?.id, studio.routeProvider != nil {
                Button { continueReply(entry) } label: {
                    Label("Continue in draft", systemImage: "text.append").font(.subheadline.weight(.medium)).frame(minHeight: 44)
                }.buttonStyle(Press()).foregroundStyle(Ink.accent)
                    .disabled(studio.working != nil || studio.preparingBrief)
                    .accessibilityHint("Adds the end of this answer to your message for review.")
                    .accessibilityIdentifier("continue-reply")
            }
        }
        .background(highlighted == entry.id ? Ink.accent.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder private func replyActions(_ entry: Entry, hasMenu: Bool) -> some View {
        let latest = entry.id == thread.messages.last?.id
        let strip = HStack(spacing: Space.sm) {
            if latest {
                CopyControl(text: entry.text, label: "Copy reply")
                Button { quote(entry) } label: {
                    Label("Quote", systemImage: "quote.bubble").frame(minWidth: 44, minHeight: 44)
                }.accessibilityLabel("Quote reply")
                if entry.state == .complete, studio.routeProvider != nil {
                    RegenerateButton(entry: entry)
                }
            }
            if !hasMenu {
                Menu {
                    messageMenu(entry, inlineActions: latest)
                } label: {
                    Image(systemName: "ellipsis").font(.body.weight(.semibold))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("More reply actions")
                .accessibilityIdentifier("reply-actions")
            }
        }
        .font(.caption.weight(.medium)).foregroundStyle(Ink.muted).buttonStyle(Press())
        ViewThatFits(in: .horizontal) {
            strip.fixedSize()
            strip.labelStyle(.iconOnly)
        }
    }

    @ViewBuilder private func messageMenu(_ entry: Entry, inlineActions: Bool = false) -> some View {
        ForEach(ChatLongPressAction.allCases) { action in
            if action.isAvailable(for: entry) && !(inlineActions && (action == .copy || action == .quote)) {
                Button { perform(action, on: entry) } label: { Label(action.title, systemImage: action.symbol) }
            }
        }
        if entry.role == .assistant && entry.state != .writing && !entry.text.isEmpty {
            Button("Read aloud") { read(entry) }
            Button("Share reply as image", systemImage: "photo") { readingSheet = .image(entry.id) }
            Button("Ask Aside", systemImage: "text.magnifyingglass") { readingSheet = .aside(entry.id) }
                .disabled(studio.routeProvider == nil)
                .accessibilityIdentifier("ask-aside")
            if let elapsed = entry.elapsed {
                let duration = String(format: "%.1f s", elapsed)
                let stats = (entry.usage?.total).map { "\(duration) · \($0) tokens" } ?? duration
                Label(stats, systemImage: "clock").accessibilityLabel("Reply details, \(stats)")
            }
        }
        if entry.state != .writing {
            Button("Collapse message", systemImage: "chevron.up") { collapsed.insert(entry.id) }
        }
        if entry.role == .user { Button("Edit and resend") { studio.editPrompt(entry) } }
        if !studio.ephemeral {
            Button("Bookmark message") { studio.bookmark(entry, text: entry.text) }
            let marked = markStore.marks.milestones[thread.id]?.contains(entry.id) == true
            Button(marked ? "Remove milestone" : "Mark milestone", systemImage: marked ? "flag.fill" : "flag") {
                markStore.update(studio, threadID: thread.id) { $0.toggle(thread: thread.id, entry: entry.id) }
            }
            if entry.role == .assistant, entry.state == .complete, !entry.text.isEmpty {
                ReadingRatingMenu(threadID: thread.id, entryID: entry.id, store: markStore)
            }
        }
        Button { branch(entry) } label: { Label("Branch from here", systemImage: "arrow.triangle.branch") }.disabled(entry.state == .writing)
    }

    private func perform(_ action: ChatLongPressAction, on entry: Entry) {
        guard !studio.locked, studio.thread?.id == thread.id, action.isAvailable(for: entry) else { return }
        switch action {
        case .menu: break
        case .reply: reply()
        case .quote: quote(entry)
        case .copy:
            UIPasteboard.general.setItems([["public.utf8-plain-text": entry.text]],
                                          options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)])
        }
    }

    @discardableResult private func reveal(_ id: UUID, proxy: ScrollViewProxy) -> Bool {
        guard studio.library.lastThread == thread.id else { return false }
        if studio.focusEntry == id { studio.focusEntry = nil }
        if searchTarget == id { searchTarget = nil }
        guard thread.messages.contains(where: { $0.id == id }) else { return false }
        collapsed.remove(id)
        pauseFollowing(); highlighted = id
        proxy.scrollTo(id, anchor: .center)
        return true
    }

    private func observe(_ extent: ChatExtent, proxy: ScrollViewProxy) {
        let previous = measurements.last
        measurements.last = extent
        let layoutChanged = previous.map { abs(extent.height - $0.height) > 0.5 || abs(extent.viewport - $0.viewport) > 0.5 } ?? true
        let gap = extent.bottom - extent.viewport
        let atBottom = extent.viewport > 0 && extent.height > 0 && gap <= 1
        if nearEnd != atBottom { nearEnd = atBottom }
        if !layoutChanged, let previous, voiceOver, abs(extent.bottom - previous.bottom) > 0.5 {
            trackingScroll = true
        }
        if following, !atBottom, !layoutChanged, let previous, extent.bottom > previous.bottom + 0.5 {
            trackingScroll = true
            pauseFollowing()
        } else if atBottom && returningToEnd && !dragging {
            following = true; returningToEnd = false
        }
        if layoutChanged && gap > 1 { scheduleCatchUp(proxy) }
    }
    private func followLatest(_ proxy: ScrollViewProxy) {
        cancelCatchUp(); trackingScroll = false; following = true; returningToEnd = false; highlighted = nil; toEnd(proxy)
    }
    private func pauseFollowing() { following = false; returningToEnd = false; cancelCatchUp() }
    private func cancelCatchUp() { catchUp?.cancel(); catchUp = nil }
    private func toEnd(_ proxy: ScrollViewProxy) {
        var transaction = Transaction(animation: nil); transaction.disablesAnimations = true
        withTransaction(transaction) { proxy.scrollTo(Anchor.end, anchor: .bottom) }
    }
    private func scheduleCatchUp(_ proxy: ScrollViewProxy) {
        guard following, !dragging, !voiceOver, catchUp == nil else { return }
        catchUp = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            catchUp = nil
            if following && !dragging && !voiceOver { toEnd(proxy) }
        }
    }
}

private struct ChatExtent: Equatable { let height: CGFloat; let bottom: CGFloat; let viewport: CGFloat }
private final class ChatMeasurements { var last: ChatExtent? }
private struct ChatBottomKey: PreferenceKey {
    static var defaultValue: ChatExtent? { nil }
    static func reduce(value: inout ChatExtent?, nextValue: () -> ChatExtent?) { value = nextValue() ?? value }
}

struct MessageRow: View, Equatable {
    let entry: Entry
    let model: String
    let readingSize: ChatReadingSize
    let style: ReadingStyle
    let checkingLocation: Bool
    @State private var selectedAttachment: ConversationAttachment?
    @AppMotion private var motion
    @Environment(\.dynamicTypeSize) private var type
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.entry == rhs.entry && lhs.model == rhs.model && lhs.readingSize == rhs.readingSize &&
        lhs.style == rhs.style && lhs.checkingLocation == rhs.checkingLocation
    }

    var body: some View {
        if entry.role == .user {
            let minimal = style.layout == .minimal
            VStack(alignment: .leading, spacing: Space.sm) {
                if minimal || (style.avatars && style.layout == .bubble) {
                    HStack {
                        if style.avatars { Image(systemName: "person.crop.circle").accessibilityHidden(true) }
                        Text("You")
                    }.font(.caption.bold()).foregroundStyle(Ink.muted)
                }
                if let file = entry.upload {
                    Button {
                        selectedAttachment = ConversationAttachment(entryID: entry.id, turn: 0, offset: entry.photoIDs.count, kind: .file(file))
                    } label: {
                        Label(file.name, systemImage: UploadContent.imageType(file.mime) == nil ? "doc" : "photo")
                            .font(.subheadline.weight(.medium)).multilineTextAlignment(.leading)
                            .frame(minHeight: 44).foregroundStyle(Ink.paper)
                    }
                    .buttonStyle(Press()).accessibilityHint("Preview original attachment")
                    .sheet(item: $selectedAttachment) { AttachmentPreview(item: $0) }
                }
                if !entry.photoIDs.isEmpty { MessagePhotoStrip(ids: entry.photoIDs) }
                if !entry.text.isEmpty { plainText }
            }
            .padding(.horizontal, minimal ? 0 : Space.md).padding(.vertical, minimal ? 0 : style.blockSpacing)
            .background(minimal ? Color.clear : Ink.raised, in: RoundedRectangle(cornerRadius: 21, style: .continuous))
            .padding(.leading, type.isAccessibilitySize || minimal ? 0 : Space.xl)
            .frame(maxWidth: .infinity, alignment: minimal ? .leading : .trailing)
        } else {
            VStack(alignment: .leading, spacing: style.blockSpacing) {
                HStack(spacing: 8) {
                    if style.avatars { Seal(size: 18, tint: Ink.paper) }
                    Text(verbatim: model).font(.caption.weight(.semibold)).foregroundStyle(Ink.muted)
                }.accessibilityElement(children: .combine).accessibilityLabel("Assistant, \(model)")
                if entry.state == .writing {
                    if entry.text.isEmpty {
                        if checkingLocation {
                            Label("Checking live location and weather…", systemImage: "location")
                                .font(.subheadline).foregroundStyle(Ink.muted)
                        } else if style.streamingEffects && !motion.reduced { Waiting() }
                        else { Text("Waiting for reply…").font(.subheadline).foregroundStyle(Ink.muted) }
                    } else {
                        plainText
                        if style.streamingEffects && !motion.reduced {
                            ResponseWave()
                        }
                    }
                } else if !entry.text.isEmpty {
                    AnswerView(text: entry.text, entry: entry, readingSize: readingSize, style: style)
                }
                if let note = entry.note {
                    HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                        Image(systemName: entry.state == .stopped ? "stop.circle" : "exclamationmark.circle").accessibilityHidden(true)
                        Text(verbatim: note)
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(entry.state == .failed ? Ink.error : Ink.muted)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(style.layout == .bubble ? 12 : 0)
            .background(style.layout == .bubble ? Ink.surface : Color.clear, in: RoundedRectangle(cornerRadius: 19))
        }
    }

    private var plainText: some View {
        Text(verbatim: entry.text).font(readingSize.bodyFont).fontDesign(style.fontDesign)
            .lineSpacing(style.lineSpacing(readingSize)).textSelection(.enabled)
    }

}

struct RouteSheet: View {
    @EnvironmentObject var studio: Studio
    @Environment(\.dismiss) var dismiss
    var body: some View {
        NavigationStack {
            Group {
                if let t = studio.thread, t.sharedText == nil || t.isRevision == true {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            Kicker("Pinned to this thread")
                            VStack(alignment: .leading, spacing: 4) {
                                Text(ModelName.display(t.route.model)).font(.title2)
                                Text(t.route.model).font(.system(.footnote, design: .monospaced)).foregroundStyle(Ink.muted).textSelection(.enabled)
                            }
                            Text(studio.routeProvider?.name ?? t.route.providerName)
                            if let p = studio.routeProvider { Text(p.base).font(.system(.footnote, design: .monospaced)).foregroundStyle(Ink.muted) }
                            NoteBox(icon: "pin", text: "This chat stays with its original provider and model.")
                            if !studio.ephemeral, studio.library.providers.contains(where: { !($0.favorites ?? []).isEmpty }) {
                                Menu {
                                    FavoriteModelActions { dismiss() }
                                } label: {
                                    Label("Copy draft to a favorite model", systemImage: "star").frame(minHeight: 44)
                                }
                                Text("Starts a new chat with your draft and attachments. Earlier messages stay here.")
                                    .font(.footnote).foregroundStyle(Ink.muted)
                            }
                            if !studio.ephemeral, !studio.draftPhotos.isEmpty {
                                NavigationLink {
                                    ModelList(fixed: nil, copyingFrom: t.id) { dismiss() }
                                        .navigationTitle("Choose a model")
                                        .navigationBarTitleDisplayMode(.inline)
                                } label: {
                                    ActionLabel(title: "Copy photo draft to a new chat", icon: "photo.on.rectangle", filled: true)
                                }
                                .buttonStyle(Press()).accessibilityIdentifier("copy-photo-draft")
                                .disabled(!studio.pendingPhotoImports.isEmpty)
                                Text("Choose another model for the draft. The original chat keeps its copy. No previous messages are included.")
                                    .font(.footnote).foregroundStyle(Ink.muted)
                            }
                            Button {
                                studio.deferUntilSheetDismiss { studio.requestNewChat { studio.tab = .chat } }
                                dismiss()
                            } label: { ActionLabel(title: "Start new conversation", icon: "square.and.pencil", filled: studio.draftPhotos.isEmpty) }.buttonStyle(Press())
                        }.padding(20)
                    }
                } else { ModelList(fixed: nil) { dismiss() } }
            }
            .canvas()
            .navigationTitle("Conversation route")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
