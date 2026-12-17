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
    @State private var composerFrame: CGRect = .zero
    @State private var toolsSheet = false
    @State private var temporaryChat = false
    @State private var branching: Entry?
    @State private var jumpTo: UUID?
    @State private var routeSheet = false
    @State private var sentReply: UUID?
    @State private var stops = 0
    @AppStorage("chat.readingSize") private var readingSizeRaw = ChatReadingSize.standard.rawValue
    @StateObject private var reader = ReplyReader()
    #if DEBUG
    @State private var photoFixtureInstalled = false
    #endif

    private var readingSize: ChatReadingSize { ChatReadingSize(rawValue: readingSizeRaw) ?? .standard }

    init(drawerObscuresChat: Bool = false, showDrawer: @escaping () -> Void) {
        self.drawerObscuresChat = drawerObscuresChat
        self.showDrawer = showDrawer
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if let thread = studio.thread {
                ChatTranscript(thread: thread, searchTarget: $jumpTo, sentReply: sentReply,
                               read: { reader.read($0) }, branch: { branching = $0 }, quote: { entry in
                                   if studio.quote(entry.id, in: thread.id) { composing = true }
                               }, continueReply: { entry in
                                   if studio.prepareContinuation(entry.id, in: thread.id) { composing = true }
                               })
                    .environment(\.chatReadingSize, readingSize)
                    .id(thread.id)
            } else { welcome }
            composer
        }
        .canvas()
        .onPreferenceChange(ChatComposerFrameKey.self) { composerFrame = $0 }
        .simultaneousGesture(SpatialTapGesture(coordinateSpace: .global).onEnded { tap in
            guard composing, !composerFrame.contains(tap.location) else { return }
            composing = false
        })
        .scrollDismissesKeyboard(.interactively)
        #if DEBUG
        .onAppear {
            if !photoFixtureInstalled { photoFixtureInstalled = true; ChatPhotoUITestFixture.install(in: studio) }
        }
        #endif
        .sheet(isPresented: $toolsSheet, onDismiss: {
            if let item = studio.pendingToolFromChat { studio.pendingToolFromChat = nil; studio.showAssistant(item) }
        }) { ConversationTools { jumpTo = $0 }.environmentObject(studio).presentationDragIndicator(.visible) }
        .fullScreenCover(isPresented: $temporaryChat) { TemporaryRoom(studio: studio.temporary()) }
        .sheet(item: $branching) { BranchPicker(entry: $0).environmentObject(studio).presentationDragIndicator(.visible) }
        .sheet(isPresented: $routeSheet) { RouteSheet().environmentObject(studio).presentationDragIndicator(.visible) }
        .sensoryFeedback(.impact(weight: .light), trigger: sentReply)
        .sensoryFeedback(.selection, trigger: stops)
        .onChange(of: studio.library.lastThread) { _, _ in reader.stop() }
        .onChange(of: studio.assistantSheet) { _, sheet in if sheet == .voice { reader.stop() } }
        .onChange(of: drawerObscuresChat) { _, open in if open { composing = false } }
        .onChange(of: scenePhase) { _, phase in if phase != .active { reader.stop() } }
        .onDisappear { reader.stop() }
    }

    private var header: some View {
        HStack(spacing: 8) {
            if drawerObscuresChat {
                burgerButton.accessibilityHidden(true)
            } else {
                Button { composing = false; showDrawer() } label: { burgerButton }
                    .accessibilityLabel("Open sidebar")
                    .accessibilityIdentifier("sidebar")
            }

            if studio.thread != nil {
                routeButton(compact: true)
            }

            Spacer(minLength: 4)

            if studio.routeProvider != nil, studio.routeModel != nil {
                effortButton
            }

            if studio.thread != nil {
                Button { composing = false; studio.newChat() } label: {
                    glassCircleIcon("square.and.pencil")
                }
                .accessibilityLabel("New conversation")
                .accessibilityIdentifier("newChat")
            } else if !studio.ephemeral {
                Button { composing = false; temporaryChat = true } label: {
                    glassCircleIcon("theatermasks")
                }
                .accessibilityLabel("Start temporary chat")
                .accessibilityIdentifier("temporary-chat")
            }
        }
        .buttonStyle(Press())
        .foregroundStyle(Ink.paper)
        .frame(maxWidth: 680)
        .padding(.horizontal, 14)
        .padding(.top, heightClass == .compact ? 2 : 6)
        .padding(.bottom, heightClass == .compact ? 2 : 4)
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
            if studio.thread != nil || type.isAccessibilitySize {
                glassCircleIcon("slider.horizontal.3")
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "slider.horizontal.3").font(.caption.weight(.semibold))
                    Text("Effort: \(selected)").font(.subheadline.weight(.medium)).lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(Ink.muted)
                }
                .foregroundStyle(Ink.paper)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .floatingCapsule()
            }
        }
        .accessibilityLabel("Reasoning effort")
        .accessibilityValue(selected)
        .accessibilityIdentifier("reasoning-effort")
        .disabled(studio.locked)
        .accessibilityHint("Choose a level for this chat. Auto uses the provider’s default.")
    }

    private var welcome: some View {
        GeometryReader { viewport in
            ScrollView {
                VStack(spacing: 20) {
                    Seal(size: 46, tint: Ink.ember)

                    Text("What’s on your mind?")
                        .font(.system(.largeTitle, design: .serif))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Ink.paper)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)

                    routeButton(compact: false)
                }
                .frame(maxWidth: 440)
                .padding(.horizontal, 28)
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity, minHeight: viewport.size.height, alignment: .center)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private var routeTitle: String {
        if let t = studio.thread { return "\(studio.routeProvider?.name ?? t.route.providerName) · \(ModelName.display(t.route.model))" }
        if let p = studio.routeProvider { return "\(p.name) · \(p.selected.map(ModelName.display) ?? "Choose model")" }
        return "Choose a provider"
    }

    private func routeButton(compact: Bool) -> some View {
        let empty = studio.thread == nil && studio.library.providers.isEmpty
        return Button {
            composing = false
            if empty { studio.tab = .providers } else { routeSheet = true }
        } label: {
            if compact {
                if type.isAccessibilitySize {
                    glassCircleIcon("point.3.connected.trianglepath.dotted")
                } else {
                    HStack(spacing: 5) {
                        Text(studio.thread.map { ModelName.display($0.route.model) } ?? routeTitle)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Ink.muted)
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .floatingCapsule()
                }
            } else {
                HStack(spacing: 7) {
                    if empty { Image(systemName: "plus").font(.footnote.weight(.semibold)) }
                    Text(empty ? "Connect a provider" : routeTitle)
                        .font(.subheadline.weight(.medium))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                    if !empty { Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(Ink.muted) }
                }
                .foregroundStyle(empty ? Ink.accent : Ink.paper)
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
                .frame(minHeight: 44)
                .floatingCapsule()
            }
        }
        .buttonStyle(Press())
        .accessibilityLabel(empty ? "Connect a provider" : "Provider and model, \(routeTitle)")
        .accessibilityIdentifier(empty ? "connectProvider" : "route")
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 2) {
            if reader.active != nil {
                Button { reader.stop() } label: {
                    Label("Stop reading aloud", systemImage: "stop.circle")
                        .font(.subheadline)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 40)
                        .floatingCapsule()
                }
            }
            if studio.resolvingLiveContext {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.mini).tint(Ink.accent)
                    Text("Checking live location & weather…").font(.footnote).foregroundStyle(Ink.muted)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
            }
            if studio.thread != nil && studio.routeProvider == nil {
                Text("Provider removed. Start a new conversation to use another provider.")
                    .font(.footnote)
                    .foregroundStyle(Ink.muted)
                    .padding(.horizontal, 8)
            }
            if let file = studio.uploadDraft {
                attachment(file.name, icon: "doc", removal: "Remove original file") { studio.uploadDraft = nil }
            }
            if let id = studio.working, !studio.busyHere {
                Button("View active reply") { composing = false; studio.open(id) }
                    .font(.subheadline)
                    .frame(minHeight: 40)
                    .padding(.horizontal, 8)
            }

            if !studio.draftPhotos.isEmpty { DraftPhotoStrip(photos: $studio.draftPhotos) }
            // Keep photo import reachable without first opening Chat tools.
            HStack(alignment: .bottom, spacing: 6) {
                ChatPhotoImportButtons(inline: true)

                Button { composing = false; toolsSheet = true } label: {
                    Image(systemName: studio.sharedDrafts.isEmpty ? "plus" : "tray.full.fill")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(Ink.paper)
                        .frame(width: 36, height: 36)
                        .background(Color.white.opacity(0.08), in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Chat tools")
                .accessibilityIdentifier("chat-tools")

                TextField("Message Permuse…", text: $studio.draft, axis: .vertical)
                    .lineLimit(1...(type.isAccessibilitySize || heightClass == .compact ? 2 : 3))
                    .textFieldStyle(.plain)
                    .font(.body)
                    .focused($composing)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                    .accessibilityLabel("Message")
                    .accessibilityIdentifier("composer")
                    .background {
                        GeometryReader { proxy in
                            Color.clear.preference(key: ChatComposerFrameKey.self, value: proxy.frame(in: .global))
                        }
                    }

                if !studio.busyHere && studio.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && studio.draftPhotos.isEmpty && studio.uploadDraft == nil {
                    Button { composing = false; reader.stop(); studio.assistantSheet = .voice } label: {
                        Image(systemName: "waveform")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Ink.canvas)
                            .frame(width: 36, height: 36)
                            .background(Ink.paper, in: Circle())
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Voice conversation")
                    .accessibilityIdentifier("open-voice")
                }

                sendControl
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .floating(28, prominent: true)
        }
        .buttonStyle(Press())
        .frame(maxWidth: 640)
        .padding(.horizontal, 14)
        .padding(.top, 2)
        .padding(.bottom, 4)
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
            Button { if studio.busyHere { studio.stop(); stops += 1 } } label: { actionGlyph("stop.fill", enabled: true) }
                .accessibilityLabel("Stop response")
                .accessibilityIdentifier("stop")
        } else if !studio.ephemeral, let command = AssistantCommand.parse(studio.draft) {
            Button {
                guard !studio.busyHere, AssistantCommand.parse(studio.draft) == command else { return }
                composing = false; studio.runCommand(command)
            } label: { actionGlyph(command.destination.icon, enabled: true) }
                .accessibilityLabel("Open " + command.destination.title)
                .accessibilityIdentifier("run-command")
        } else {
            Button(action: send) { actionGlyph("arrow.up", enabled: studio.canSend) }
                .disabled(!studio.canSend)
                .accessibilityLabel("Send message")
                .accessibilityIdentifier("send")
        }
    }

    private func actionGlyph(_ name: String, enabled: Bool) -> some View {
        Image(systemName: name)
            .font(.system(size: 16, weight: .semibold))
            .frame(width: 36, height: 36)
            .foregroundStyle(enabled ? Ink.canvas : Ink.muted)
            .background(enabled ? Ink.accent : Color.white.opacity(0.08), in: Circle())
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }

    private func send() {
        guard studio.canSend, studio.ephemeral || AssistantCommand.parse(studio.draft) == nil else { return }
        studio.send()
        if studio.busyHere, let reply = studio.thread?.messages.last, reply.state == .writing {
            sentReply = reply.id; composing = false
        }
    }
}

private struct ChatTranscript: View {
    let thread: ChatThread
    @Binding var searchTarget: UUID?
    let sentReply: UUID?
    let read: (Entry) -> Void
    let branch: (Entry) -> Void
    let quote: (Entry) -> Void
    let continueReply: (Entry) -> Void
    @EnvironmentObject private var studio: Studio
    @Environment(\.chatReadingSize) private var environmentReadingSize
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @AppMotion private var motion
    @State private var following = true
    @State private var nearEnd = true
    @State private var returningToEnd = false
    @State private var measurements = ChatMeasurements()
    @State private var highlighted: UUID?
    @State private var catchUp: Task<Void, Never>?
    @GestureState private var dragging = false
    private enum Anchor: Hashable { case end }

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
                .coordinateSpace(name: thread.id)
                .scrollDismissesKeyboard(.interactively)
                .simultaneousGesture(readingGesture)
                .onPreferenceChange(ChatBottomKey.self) { if let extent = $0 { observe(extent, proxy: proxy) } }
                .onAppear {
                    if let target = studio.focusEntry ?? searchTarget, reveal(target, proxy: proxy) { return }
                    if !voiceOver { toEnd(proxy) }
                }
                .onChange(of: studio.focusEntry) { _, target in if let target { reveal(target, proxy: proxy) } }
                .onChange(of: searchTarget) { _, target in if let target { reveal(target, proxy: proxy) } }
                .onChange(of: sentReply) { _, id in
                    if let id, id == thread.messages.last?.id { followLatest(proxy) }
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
                        Button { followLatest(proxy) } label: {
                            Image(systemName: "arrow.down").font(.body.weight(.semibold)).frame(width: 44, height: 44).floatingCircle()
                        }.buttonStyle(Press()).padding(10).accessibilityLabel("Jump to latest message").accessibilityIdentifier("jump-to-latest")
                    }
                }
            }
        }
    }

    private var pages: some View {
        VStack(spacing: 0) {
            LazyVStack(alignment: .leading, spacing: 24) {
                Text(verbatim: thread.title)
                    .font(.system(.title2, design: .serif).weight(.regular))
                    .foregroundStyle(Ink.paper)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 2)
                ForEach(thread.messages) { entry in row(entry).id(entry.id) }
            }.padding(.horizontal, 20).padding(.vertical, 16).frame(maxWidth: 640, alignment: .leading)
            Color.clear.frame(height: 1).id(Anchor.end).accessibilityHidden(true)
        }.frame(maxWidth: .infinity)
    }

    private var readingGesture: some Gesture {
        DragGesture(minimumDistance: 8)
            .updating($dragging) { value, state, _ in state = abs(value.translation.height) > abs(value.translation.width) }
            .onChanged { value in
                guard abs(value.translation.height) > abs(value.translation.width) else { return }
                if following { pauseFollowing() }
                returningToEnd = value.translation.height < 0
            }
            .onEnded { value in
                if returningToEnd && nearEnd && value.translation.height < 0 { following = true; returningToEnd = false }
            }
    }

    private func row(_ entry: Entry) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            MessageRow(entry: entry, model: ModelName.display(entry.model ?? thread.route.model), readingSize: environmentReadingSize,
                       quote: { quote(entry) }).equatable()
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
            .contextMenu {
                if entry.state != .writing && !entry.text.isEmpty {
                    Button("Quote in reply", systemImage: "quote.bubble") { quote(entry) }
                }
                if entry.role == .assistant && entry.state != .writing && !entry.text.isEmpty { Button("Read aloud") { read(entry) } }
                if entry.role == .user { Button("Edit and resend") { studio.editPrompt(entry) } }
                Button("Bookmark message") { studio.bookmark(entry, text: entry.text) }
                Button { branch(entry) } label: { Label("Branch from here", systemImage: "arrow.triangle.branch") }.disabled(entry.state == .writing)
            }
            .accessibilityAction(named: "Branch from here") { if entry.state != .writing { branch(entry) } }
    }

    @discardableResult private func reveal(_ id: UUID, proxy: ScrollViewProxy) -> Bool {
        guard studio.library.lastThread == thread.id else { return false }
        if studio.focusEntry == id { studio.focusEntry = nil }
        if searchTarget == id { searchTarget = nil }
        guard thread.messages.contains(where: { $0.id == id }) else { return false }
        pauseFollowing(); highlighted = id
        proxy.scrollTo(id, anchor: .center)
        return true
    }

    private func observe(_ extent: ChatExtent, proxy: ScrollViewProxy) {
        let previous = measurements.last
        measurements.last = extent
        let layoutChanged = previous.map { abs(extent.height - $0.height) > 0.5 || abs(extent.viewport - $0.viewport) > 0.5 } ?? true
        let gap = extent.bottom - extent.viewport
        let atBottom = gap < 24
        if nearEnd != atBottom { nearEnd = atBottom }
        if following, !atBottom, !layoutChanged, let previous, extent.bottom > previous.bottom + 0.5 {
            pauseFollowing()
        } else if atBottom && returningToEnd && !dragging {
            following = true; returningToEnd = false
        }
        if layoutChanged && gap > 1 { scheduleCatchUp(proxy) }
    }
    private func followLatest(_ proxy: ScrollViewProxy) {
        cancelCatchUp(); following = true; returningToEnd = false; highlighted = nil; toEnd(proxy)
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
    let quote: () -> Void
    @Environment(\.dynamicTypeSize) private var type
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.entry == rhs.entry && lhs.model == rhs.model && lhs.readingSize == rhs.readingSize }

    var body: some View {
        if entry.role == .user {
            VStack(alignment: .leading, spacing: 6) {
                if let file = entry.upload { Label(file.name, systemImage: "doc").font(.caption).foregroundStyle(Ink.muted) }
                if !entry.photoIDs.isEmpty { MessagePhotoStrip(ids: entry.photoIDs) }
                Text(verbatim: entry.text).font(readingSize.bodyFont).lineSpacing(readingSize.lineSpacing).textSelection(.enabled)
            }
            .padding(.horizontal, 15).padding(.vertical, 12)
            .panel(Ink.raised, radius: 19)
            .padding(.leading, type.isAccessibilitySize ? 0 : 28).frame(maxWidth: .infinity, alignment: .trailing)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Seal(size: 20, tint: Ink.accent)
                    Text(verbatim: model).font(.caption.weight(.semibold)).foregroundStyle(Ink.muted)
                }.accessibilityElement(children: .combine).accessibilityLabel("Assistant, \(model)")
                if entry.state == .writing {
                    if entry.text.isEmpty { Waiting() }
                    else { Text(verbatim: entry.text).font(readingSize.bodyFont).lineSpacing(readingSize.lineSpacing).textSelection(.enabled) }
                } else if !entry.text.isEmpty { AnswerView(text: entry.text, entry: entry, readingSize: readingSize) }
                if let note = entry.note {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: entry.state == .stopped ? "stop.circle" : "exclamationmark.circle").accessibilityHidden(true)
                        Text(verbatim: note)
                    }.font(.footnote).foregroundStyle(Ink.accent)
                }
                if entry.state != .writing { footer }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var footer: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 16))
        return layout {
            if !entry.text.isEmpty {
                CopyControl(text: entry.text, label: "Copy reply")
                Button(action: quote) {
                    Label("Quote", systemImage: "quote.bubble")
                        .font(.caption.weight(.medium)).foregroundStyle(Ink.muted).frame(minHeight: 44)
                }.buttonStyle(Press()).accessibilityLabel("Quote reply")
            }
            if let elapsed = entry.elapsed {
                let duration = String(format: "%.1f s", elapsed)
                Text(verbatim: (entry.usage?.total).map { "\(duration) · \($0) tokens" } ?? duration)
                    .font(.caption).monospacedDigit().foregroundStyle(Ink.muted)
            }
        }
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
                            NoteBox(icon: "pin", text: "Every message in this conversation goes to the same provider and model. Start a new conversation to change them.")
                            Button { studio.newChat(); dismiss() } label: { ActionLabel(title: "Start new conversation", icon: "square.and.pencil", filled: true) }.buttonStyle(Press())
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
