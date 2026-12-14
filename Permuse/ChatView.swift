import SwiftUI

struct ChatView: View {
    var drawerObscuresChat = false
    let showDrawer: () -> Void
    @EnvironmentObject private var studio: Studio
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var composing: Bool
    @State private var toolsSheet = false
    @State private var branching: Entry?
    @State private var jumpTo: UUID?
    @State private var routeSheet = false
    @State private var effortSheet = false
    @State private var sentReply: UUID?
    @State private var stops = 0
    @StateObject private var reader = ReplyReader()

    init(drawerObscuresChat: Bool = false, showDrawer: @escaping () -> Void) {
        self.drawerObscuresChat = drawerObscuresChat
        self.showDrawer = showDrawer
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if let thread = studio.thread {
                ChatTranscript(thread: thread, searchTarget: $jumpTo, sentReply: sentReply,
                               read: { reader.read($0) }, branch: { branching = $0 }).id(thread.id)
            } else { welcome }
            composer
        }
        .background(Color.indigo.opacity(0.07)).canvas()
        .sheet(isPresented: $toolsSheet, onDismiss: {
            if let item = studio.pendingToolFromChat { studio.pendingToolFromChat = nil; studio.showAssistant(item) }
        }) { ConversationTools { jumpTo = $0 }.environmentObject(studio).presentationDragIndicator(.visible) }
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
        HStack(spacing: 2) {
            if drawerObscuresChat { glyph("sidebar.left").accessibilityHidden(true) }
            else {
                Button { composing = false; showDrawer() } label: { glyph("sidebar.left") }
                    .accessibilityLabel("Open sidebar").accessibilityIdentifier("sidebar")
            }
            if studio.thread != nil { routeButton(compact: true) }
            Spacer(minLength: 2)
            if studio.routeProvider != nil, studio.routeModel != nil { effortButton }
            Button { composing = false; reader.stop(); studio.assistantSheet = .voice } label: { glyph("waveform") }
                .accessibilityLabel("Voice conversation").accessibilityIdentifier("open-voice")
            Button { composing = false; studio.newChat() } label: { glyph("square.and.pencil") }
                .accessibilityLabel("New conversation").accessibilityIdentifier("newChat")
        }
        .buttonStyle(Press()).foregroundStyle(Ink.paper).frame(maxWidth: 680)
        .padding(.horizontal, 12).padding(.vertical, heightClass == .compact ? 0 : 3)
    }

    private func glyph(_ name: String) -> some View {
        Image(systemName: name).font(.body.weight(.medium)).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
    }

    private var effortButton: some View {
        let selected = studio.reasoningEffort?.title ?? "Auto"
        return Button { composing = false; effortSheet = true } label: {
            if studio.thread != nil || type.isAccessibilitySize { glyph("slider.horizontal.3") }
            else {
                Label("Effort: \(selected)", systemImage: "slider.horizontal.3").font(.subheadline)
                    .foregroundStyle(Ink.muted).padding(.horizontal, 8).frame(minHeight: 44).contentShape(Rectangle())
            }
        }
        .accessibilityLabel("Reasoning effort").accessibilityValue(selected)
        .accessibilityIdentifier("reasoning-effort").disabled(studio.locked)
        .confirmationDialog("Reasoning effort", isPresented: $effortSheet, titleVisibility: .visible) {
            Button("Auto") { studio.setEffort(nil) }
            ForEach(ReasoningEffort.allCases, id: \.self) { level in Button(level.title) { studio.setEffort(level) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Choose how much reasoning to request for the next message. Not all models support explicit levels. Auto uses the provider’s default.")
        }
    }

    private var welcome: some View {
        GeometryReader { viewport in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 12) {
                        FoldedPageMark().frame(width: 34, height: 42).accessibilityHidden(true)
                        Text(studio.ephemeral ? "Temporary chat" : "Permuse").font(.subheadline.weight(.semibold))
                            .foregroundStyle(Ink.muted)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Text("What’s on your mind?").font(.system(.largeTitle, design: .serif, weight: .medium))
                            .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                        Text(studio.routeProvider == nil ? "Choose where to send your first question." : "Ask a question or bring a document to read together.")
                            .font(.body).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    routeButton(compact: false)
                    if !studio.ephemeral {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 22) { starter(.images); starter(.skills) }.fixedSize(horizontal: true, vertical: false)
                            VStack(alignment: .leading, spacing: 0) { starter(.images); starter(.skills) }
                        }
                    }
                }
                .frame(maxWidth: 440, alignment: .leading).padding(.horizontal, 28).padding(.vertical, 20)
                .frame(maxWidth: .infinity, minHeight: viewport.size.height, alignment: .center)
            }.scrollBounceBehavior(.basedOnSize).scrollDismissesKeyboard(.interactively)
        }
    }

    private func starter(_ item: AssistantDestination) -> some View {
        Button { composing = false; studio.showAssistant(item) } label: {
            Label(item == .images ? "Create image" : "Use a skill", systemImage: item.icon)
                .font(.subheadline.weight(.medium)).foregroundStyle(Ink.paper).frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(Press()).accessibilityIdentifier("starter-" + item.rawValue)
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
                if type.isAccessibilitySize { glyph("point.3.connected.trianglepath.dotted") }
                else {
                    HStack(spacing: 5) {
                        Text(studio.thread.map { ModelName.display($0.route.model) } ?? routeTitle).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(Ink.muted)
                    }.padding(.horizontal, 5).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
            } else {
                HStack(spacing: 8) {
                    Image(systemName: empty ? "plus" : "point.3.connected.trianglepath.dotted")
                    Text(empty ? "Connect a provider" : routeTitle).multilineTextAlignment(.leading)
                    if !empty { Image(systemName: "chevron.down").font(.caption2) }
                }
                .font(.subheadline.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 6).frame(minHeight: 44)
                .foregroundStyle(empty ? Ink.canvas : Ink.paper)
                .background(empty ? ChatPage.lavender : Ink.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .buttonStyle(Press()).accessibilityLabel(empty ? "Connect a provider" : "Provider and model, \(routeTitle)")
        .accessibilityIdentifier(empty ? "connectProvider" : "route")
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 2) {
            if reader.active != nil {
                Button { reader.stop() } label: { Label("Stop reading aloud", systemImage: "stop.circle") }.font(.subheadline).frame(minHeight: 44)
            }
            if studio.thread != nil && studio.routeProvider == nil {
                Text("Provider removed. Start a new conversation to use another provider.").font(.footnote).foregroundStyle(Ink.muted)
            }
            if let file = studio.uploadDraft {
                attachment(file.name, icon: "doc", removal: "Remove original file") { studio.uploadDraft = nil }
            }
            if studio.imageDraft != nil {
                attachment("Image attached", icon: "photo", removal: "Remove image") { studio.imageDraft = nil }
            }
            if let id = studio.working, !studio.busyHere {
                Button("View active reply") { composing = false; studio.open(id) }.font(.subheadline).frame(minHeight: 44)
            }
            HStack(alignment: .bottom, spacing: 2) {
                Button { composing = false; toolsSheet = true } label: {
                    glyph(studio.sharedDrafts.isEmpty ? "plus" : "tray.full.fill").foregroundStyle(Ink.muted)
                }.accessibilityLabel("Chat tools").accessibilityIdentifier("chat-tools")
                TextField("Message Permuse…", text: $studio.draft, axis: .vertical)
                    .lineLimit(1...(type.isAccessibilitySize || heightClass == .compact ? 2 : 5))
                    .textFieldStyle(.plain).font(.body).focused($composing)
                    .padding(.vertical, 10).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .accessibilityLabel("Message").accessibilityIdentifier("composer")
                sendControl
            }
            .padding(4).panel(Ink.surface, radius: 22)
        }
        .buttonStyle(Press()).frame(maxWidth: 640).padding(.horizontal, 14).padding(.vertical, 5)
    }

    private func attachment(_ name: String, icon: String, removal: String, remove: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Label(name, systemImage: icon).font(.footnote).lineLimit(2); Spacer(minLength: 2)
            Button(action: remove) { glyph("xmark.circle") }.accessibilityLabel(removal)
        }.padding(.leading, 12).foregroundStyle(Ink.muted)
    }

    @ViewBuilder private var sendControl: some View {
        if studio.busyHere {
            Button { if studio.busyHere { studio.stop(); stops += 1 } } label: { actionGlyph("stop.fill", enabled: true) }
                .accessibilityLabel("Stop response").accessibilityIdentifier("stop")
        } else if !studio.ephemeral, let command = AssistantCommand.parse(studio.draft) {
            Button {
                guard !studio.busyHere, AssistantCommand.parse(studio.draft) == command else { return }
                composing = false; studio.runCommand(command)
            } label: { actionGlyph(command.destination.icon, enabled: true) }
                .accessibilityLabel("Open " + command.destination.title).accessibilityIdentifier("run-command")
        } else {
            Button(action: send) { actionGlyph("arrow.up", enabled: studio.canSend) }.disabled(!studio.canSend)
                .accessibilityLabel("Send message").accessibilityIdentifier("send")
        }
    }

    private func actionGlyph(_ name: String, enabled: Bool) -> some View {
        Image(systemName: name).font(.body.weight(.semibold)).frame(width: 36, height: 36)
            .foregroundStyle(enabled ? Ink.canvas : Ink.muted).background(enabled ? ChatPage.lavender : Ink.raised, in: Circle())
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }

    private func send() {
        guard studio.canSend, studio.ephemeral || AssistantCommand.parse(studio.draft) == nil else { return }
        studio.send()
        // Validation can fail synchronously (e.g. the vault is locked). Keep that draft and its keyboard in place.
        if studio.busyHere, let reply = studio.thread?.messages.last, reply.state == .writing {
            sentReply = reply.id; composing = false
        }
    }
}

private enum ChatPage {
    static let lavender = Color(red: 0.80, green: 0.77, blue: 0.98)
}

/// A small folded leaf, drawn in points so it stays crisp at any display scale.
private struct FoldedPageMark: View {
    var body: some View {
        SwiftUI.Canvas { context, size in
            context.scaleBy(x: size.width / 34, y: size.height / 42)
            var leaf = Path()
            leaf.move(to: CGPoint(x: 3, y: 1)); leaf.addLine(to: CGPoint(x: 21, y: 1))
            leaf.addLine(to: CGPoint(x: 32, y: 12)); leaf.addLine(to: CGPoint(x: 32, y: 40))
            leaf.addLine(to: CGPoint(x: 3, y: 40)); leaf.closeSubpath()
            context.fill(leaf, with: .color(ChatPage.lavender))
            var fold = Path(); fold.move(to: CGPoint(x: 21, y: 1)); fold.addLine(to: CGPoint(x: 21, y: 12))
            fold.addLine(to: CGPoint(x: 32, y: 12)); fold.closeSubpath()
            context.fill(fold, with: .color(.indigo))
            var lines = Path()
            lines.move(to: CGPoint(x: 9, y: 24)); lines.addLine(to: CGPoint(x: 25, y: 24))
            lines.move(to: CGPoint(x: 9, y: 29)); lines.addLine(to: CGPoint(x: 20, y: 29))
            context.stroke(lines, with: .color(Ink.canvas), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        }
    }
}

private struct ChatTranscript: View {
    let thread: ChatThread
    @Binding var searchTarget: UUID?
    let sentReply: UUID?
    let read: (Entry) -> Void
    let branch: (Entry) -> Void
    @EnvironmentObject private var studio: Studio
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
                            Image(systemName: "arrow.down").font(.body.weight(.semibold)).frame(width: 44, height: 44).floating(22)
                        }.buttonStyle(Press()).padding(8).accessibilityLabel("Jump to latest message").accessibilityIdentifier("jump-to-latest")
                    }
                }
            }
        }
    }

    private var pages: some View {
        VStack(spacing: 0) {
            LazyVStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(studio.ephemeral ? "Temporary conversation" : "Conversation").font(.caption.weight(.semibold)).foregroundStyle(Ink.muted)
                    Text(verbatim: thread.title).font(.system(.title, design: .serif, weight: .medium))
                        .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    Rectangle().fill(ChatPage.lavender).frame(width: 32, height: 2).accessibilityHidden(true)
                }.padding(.bottom, 2)
                ForEach(thread.messages) { entry in row(entry).id(entry.id) }
            }.padding(.horizontal, 20).padding(.vertical, 18).frame(maxWidth: 640, alignment: .leading)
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
        MessageRow(entry: entry, model: ModelName.display(entry.model ?? thread.route.model)).equatable()
            .background(highlighted == entry.id ? ChatPage.lavender.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 12))
            .contextMenu {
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
            // Also respect keyboard, trackpad, and accessibility scrolling without a drag recognizer.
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
// Sampling an offset needn't invalidate every row. Publish only changes to the reading controls.
private final class ChatMeasurements { var last: ChatExtent? }
private struct ChatBottomKey: PreferenceKey {
    static var defaultValue: ChatExtent? { nil }
    static func reduce(value: inout ChatExtent?, nextValue: () -> ChatExtent?) { value = nextValue() ?? value }
}

struct MessageRow: View, Equatable {
    let entry: Entry
    let model: String
    @Environment(\.dynamicTypeSize) private var type
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.entry == rhs.entry && lhs.model == rhs.model }

    var body: some View {
        if entry.role == .user {
            VStack(alignment: .leading, spacing: 6) {
                Text("You").font(.caption.weight(.semibold)).foregroundStyle(ChatPage.lavender)
                if let file = entry.upload { Label(file.name, systemImage: "doc").font(.footnote) }
                if entry.imageID != nil { Label("Attached image", systemImage: "photo").font(.footnote) }
                Text(verbatim: entry.text).font(.body).lineSpacing(3).textSelection(.enabled)
            }
            .padding(.horizontal, 15).padding(.vertical, 12)
            .background(Ink.raised.opacity(0.78), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.leading, type.isAccessibilitySize ? 0 : 24).frame(maxWidth: .infinity, alignment: .trailing)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Seal(size: 20)
                    Text(verbatim: model).font(.subheadline.weight(.semibold)).foregroundStyle(Ink.muted)
                }.accessibilityElement(children: .combine).accessibilityLabel("Assistant, \(model)")
                if entry.state == .writing {
                    if entry.text.isEmpty { Waiting() }
                    else { Text(verbatim: entry.text).font(.body).lineSpacing(4).textSelection(.enabled) }
                } else if !entry.text.isEmpty { AnswerView(text: entry.text, entry: entry) }
                if let note = entry.note {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: entry.state == .stopped ? "stop.circle" : "exclamationmark.circle").accessibilityHidden(true)
                        Text(verbatim: note)
                    }.font(.footnote).foregroundStyle(Ink.paper)
                }
                if entry.state != .writing { footer }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var footer: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 16))
        return layout {
            if !entry.text.isEmpty { CopyControl(text: entry.text, label: "Copy reply") }
            if let elapsed = entry.elapsed {
                let duration = String(format: "%.1f s", elapsed)
                Text(verbatim: (entry.usage?.total).map { "\(duration) · \($0) tokens" } ?? duration)
                    .font(.caption).monospacedDigit().foregroundStyle(Ink.muted)
            }
        }
    }
}
struct RouteSheet: View {
    @EnvironmentObject var studio:Studio; @Environment(\.dismiss) var dismiss
    var body: some View {
        NavigationStack {
            Group {
                if let t = studio.thread, t.sharedText == nil || t.isRevision == true {
                    ScrollView { VStack(alignment:.leading,spacing:18) {
                        Kicker("Pinned to this thread")
                        VStack(alignment: .leading, spacing: 4) {
                            Text(ModelName.display(t.route.model)).font(.title2)
                            Text(t.route.model).font(.system(.footnote, design: .monospaced)).foregroundStyle(Ink.muted).textSelection(.enabled)
                        }
                        Text(studio.routeProvider?.name ?? t.route.providerName)
                        if let p = studio.routeProvider { Text(p.base).font(.system(.footnote,design:.monospaced)).foregroundStyle(Ink.muted) }
                        NoteBox(icon:"pin",text:"Every message in this conversation goes to the same provider and model. Start a new conversation to change them.")
                        Button { studio.newChat(); dismiss() } label:{ ActionLabel(title:"Start new conversation",icon:"square.and.pencil",filled:true) }.buttonStyle(Press())
                    }.padding(20) }
                } else { ModelList(fixed:nil) { dismiss() } }
            }.canvas().navigationTitle("Conversation route").navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement:.confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
