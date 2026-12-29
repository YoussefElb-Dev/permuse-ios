import SwiftUI

private struct VersionSnapshot: Identifiable {
    let position: Int
    let id: UUID
    let text: String
    let model: String?
    let usage: TokenUsage?
    let elapsed: Double?
}

private func orderedSnapshots(for entry: Entry) -> [VersionSnapshot] {
    let active = VersionSnapshot(
        position: entry.versions?.index ?? 0,
        id: entry.versions?.requestID ?? entry.id,
        text: entry.text,
        model: entry.model,
        usage: entry.usage,
        elapsed: entry.elapsed
    )
    guard let list = entry.versions else { return [active] }
    var all: [VersionSnapshot] = list.others.enumerated().map { idx, ver in
        let pos = idx < list.index ? idx : idx + 1
        return VersionSnapshot(position: pos, id: ver.requestID, text: ver.text, model: ver.model, usage: ver.usage, elapsed: ver.elapsed)
    }
    all.insert(active, at: min(max(0, list.index), all.count))
    return all.sorted { $0.position < $1.position }
}

struct ReplyVersionControls: View {
    @EnvironmentObject private var studio: Studio
    let entry: Entry
    @State private var comparing = false

    var body: some View {
        HStack(spacing: 4) {
            if let versions = entry.versions {
                Button { studio.selectReplyVersion(entryID: entry.id, position: versions.index - 1) } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44)
                }
                .disabled(versions.index == 0).accessibilityLabel("Previous answer")
                Text("\(versions.index + 1) / \(versions.others.count + 1)").monospacedDigit()
                    .accessibilityLabel("Answer \(versions.index + 1) of \(versions.others.count + 1)")
                Button { studio.selectReplyVersion(entryID: entry.id, position: versions.index + 1) } label: {
                    Image(systemName: "chevron.right").frame(width: 44, height: 44)
                }
                .disabled(versions.index == versions.others.count).accessibilityLabel("Next answer")
                Button { comparing = true } label: {
                    Label("Compare", systemImage: "rectangle.split.2x1")
                        .padding(.horizontal, 10)
                        .frame(minHeight: 34)
                        .background(Ink.controlSurface, in: Capsule())
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier("compare-replies")
                .accessibilityLabel("Compare answers")
            }
        }
        .buttonStyle(Press()).font(.caption.weight(.medium)).foregroundStyle(Ink.muted)
        .disabled(studio.working != nil)
        .sheet(isPresented: $comparing) {
            ReplyComparisonSheet(entry: entry).environmentObject(studio)
        }
        .onChange(of: studio.privacyEpoch) { _, _ in comparing = false }
        .onChange(of: studio.library.lastThread) { _, _ in comparing = false }
    }
}

private struct ReplyComparisonSheet: View {
    @EnvironmentObject private var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.verticalSizeClass) private var heightClass
    let entry: Entry
    @State private var leftIndex: Int
    @State private var rightIndex: Int

    init(entry: Entry) {
        self.entry = entry
        let active = entry.versions?.index ?? 0
        let other = active > 0 ? active - 1 : min(1, entry.versions?.others.count ?? 0)
        _leftIndex = State(initialValue: other)
        _rightIndex = State(initialValue: active)
    }

    var body: some View {
        let snapshots = orderedSnapshots(for: entry)
        let activeIndex = entry.versions?.index ?? 0
        let sideBySide = widthClass == .regular || heightClass == .compact
        NavigationStack {
            Group {
                if snapshots.count < 2 {
                    ContentUnavailableView("Nothing to compare", systemImage: "rectangle.split.2x1", description: Text("Regenerate this reply to compare two answers."))
                } else {
                    let left = snapshots.first(where: { $0.position == leftIndex }) ?? snapshots[0]
                    let right = snapshots.first(where: { $0.position == rightIndex }) ?? snapshots[min(1, snapshots.count - 1)]
                    VStack(spacing: 12) {
                        if snapshots.count > 2 {
                            HStack(spacing: 12) {
                                Picker("First", selection: $leftIndex) {
                                    ForEach(snapshots) { snap in Text(verbatim: optionTitle(snap)).tag(snap.position) }
                                }
                                Picker("Second", selection: $rightIndex) {
                                    ForEach(snapshots) { snap in Text(verbatim: optionTitle(snap)).tag(snap.position) }
                                }
                            }.pickerStyle(.menu).padding(.horizontal, 16)
                        }
                        if sideBySide {
                            HStack(alignment: .top, spacing: 12) {
                                comparisonCard(left, isActive: left.position == activeIndex)
                                comparisonCard(right, isActive: right.position == activeIndex)
                            }.padding(.horizontal, 16)
                        } else {
                            ScrollView {
                                VStack(spacing: 12) {
                                    comparisonCard(left, isActive: left.position == activeIndex)
                                    comparisonCard(right, isActive: right.position == activeIndex)
                                }.padding(.horizontal, 16).padding(.bottom, 16)
                            }
                        }
                    }.padding(.top, 8)
                }
            }
            .canvas()
            .navigationTitle("Compare answers")
            .navigationBarTitleDisplayMode(.inline)
            .privacySensitive()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func optionTitle(_ snap: VersionSnapshot) -> String {
        let name = snap.model.map { ModelName.display($0) } ?? "Answer"
        return "#" + String(snap.position + 1) + " · " + name
    }

    private func comparisonCard(_ snap: VersionSnapshot, isActive: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: snap.model.map { ModelName.display($0) } ?? "Answer " + String(snap.position + 1))
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Ink.paper).lineLimit(1)
                    let stats: [String] = [
                        "Answer " + String(snap.position + 1),
                        snap.elapsed.map { String(format: "%.1fs", $0) },
                        snap.usage?.total.map { $0.formatted() + " tok" }
                    ].compactMap { $0 }
                    Text(verbatim: stats.joined(separator: " · "))
                        .font(.caption2).foregroundStyle(Ink.muted)
                }
                Spacer(minLength: 4)
                if isActive {
                    Text("Active").font(.caption2.weight(.semibold)).foregroundStyle(Ink.accent)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Ink.selectedSurface, in: Capsule())
                } else {
                    Button("Use") {
                        studio.selectReplyVersion(entryID: entry.id, position: snap.position)
                        dismiss()
                    }
                    .font(.caption.weight(.semibold)).foregroundStyle(Ink.canvas)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Ink.accent, in: Capsule())
                    .frame(minHeight: 44)
                }
            }
            Divider().overlay(Ink.line)
            ScrollView {
                Text(verbatim: snap.text)
                    .font(.subheadline).foregroundStyle(Ink.paper)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(14)
        .panel(Ink.surface, radius: 18)
    }
}

struct RegenerateButton: View {
    @EnvironmentObject private var studio: Studio
    let entry: Entry
    @State private var review: Studio.ReviewedSend?

    var body: some View {
        Button {
            do { review = try studio.prepareRegeneration(entry.id) }
            catch { studio.notice = error.localizedDescription }
        } label: {
            Label("Regenerate", systemImage: "arrow.clockwise").frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityIdentifier("regenerate")
        .disabled(studio.working != nil || !studio.pendingPhotoImports.isEmpty || studio.preparingBrief)
        .sheet(item: $review) { request in
            RegenerationReview(entry: entry, request: request).environmentObject(studio)
        }
        .onChange(of: studio.privacyEpoch) { _, _ in review = nil }
        .onChange(of: studio.library.lastThread) { _, _ in review = nil }
    }
}

struct ReplySwipe: ViewModifier {
    @EnvironmentObject private var studio: Studio
    @Environment(\.layoutDirection) private var direction
    let entry: Entry
    let inAnswer: Bool

    func body(content: Content) -> some View {
        if let versions = entry.versions, entry.state == .complete,
           !inAnswer || (!entry.text.contains("```") && !entry.text.contains("~~~")) {
            content.simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { value in
                let dx = value.translation.width
                guard value.startLocation.x > 24, abs(dx) > 55, abs(dx) > 2 * abs(value.translation.height) else { return }
                let next = (dx < 0) == (direction == .leftToRight)
                studio.selectReplyVersion(entryID: entry.id, position: versions.index + (next ? 1 : -1))
            })
        } else { content }
    }
}

private struct FavoriteRouteOption: Identifiable, Hashable {
    let providerID: UUID
    let providerName: String
    let model: String
    var id: String { providerID.uuidString + ":" + model }
}

private struct RegenerationReview: View {
    @EnvironmentObject private var studio: Studio
    @Environment(\.dismiss) private var dismiss
    let entry: Entry
    let initialRequest: Studio.ReviewedSend
    @State private var activeRequest: Studio.ReviewedSend
    @State private var selectedRouteID: String
    @State private var issue: String?
    @State private var submitted = false
    @AppStorage("privacy.shield") private var shield = false
    @State private var approveSensitive = false

    init(entry: Entry, request: Studio.ReviewedSend) {
        self.entry = entry
        self.initialRequest = request
        _activeRequest = State(initialValue: request)
        _selectedRouteID = State(initialValue: request.provider.id.uuidString + ":" + request.model)
    }

    private var routeOptions: [FavoriteRouteOption] {
        var seen = Set<String>()
        var out: [FavoriteRouteOption] = []
        let current = FavoriteRouteOption(providerID: initialRequest.provider.id, providerName: initialRequest.provider.name, model: initialRequest.model)
        if seen.insert(current.id).inserted { out.append(current) }
        for p in studio.library.providers {
            for m in p.favorites ?? [] {
                let opt = FavoriteRouteOption(providerID: p.id, providerName: p.name, model: m)
                if seen.insert(opt.id).inserted { out.append(opt) }
            }
        }
        return out
    }

    var body: some View {
        let needsApproval = shield && activeRequest.turns.contains { !$0.images.isEmpty || $0.file != nil || Shield.contains($0.content) }
        NavigationStack {
            List {
                Section("Destination") {
                    if routeOptions.count > 1 {
                        Picker("Model", selection: $selectedRouteID) {
                            ForEach(routeOptions) { opt in
                                Text(verbatim: ModelName.display(opt.model) + " · " + opt.providerName).tag(opt.id)
                            }
                        }
                        .accessibilityIdentifier("regenerate-model-picker")
                        .onChange(of: selectedRouteID) { _, newID in
                            guard newID != activeRequest.provider.id.uuidString + ":" + activeRequest.model else { return }
                            guard let opt = routeOptions.first(where: { $0.id == newID }),
                                  let provider = studio.provider(opt.providerID) else {
                                selectedRouteID = activeRequest.provider.id.uuidString + ":" + activeRequest.model
                                return
                            }
                            do {
                                activeRequest = try studio.prepareRegeneration(entry.id, provider: provider, model: opt.model)
                                approveSensitive = false
                                issue = nil
                            } catch {
                                issue = error.localizedDescription
                                selectedRouteID = activeRequest.provider.id.uuidString + ":" + activeRequest.model
                            }
                        }
                    }
                    Text(verbatim: activeRequest.provider.base)
                    Text(verbatim: activeRequest.model)
                    if entry.replyScope == nil {
                        Text("The original context is unknown. Only the last prompt and its attachments will be sent.")
                    } else if entry.replyScope?.condensed == true {
                        Text("The previous one-time summary and the messages it replaced are omitted.")
                    }
                    Text("Review the request below. Your draft stays here. No live location will be added.")
                        .font(.footnote).foregroundStyle(Ink.muted)
                }
                ForEach(activeRequest.turns.indices, id: \.self) { index in
                    let turn = activeRequest.turns[index]
                    Section(turn.role.rawValue.capitalized) {
                        if !turn.content.isEmpty { Text(verbatim: turn.content).textSelection(.enabled) }
                        ForEach(turn.images.indices, id: \.self) { n in
                            RequestPhotoRow(data: turn.images[n], name: "Photo \(n + 1)")
                        }
                        if let image = turn.imageUpload {
                            RequestPhotoRow(data: image.data, name: image.name, original: true)
                        } else if let file = turn.file {
                            LabeledContent(file.name, value: file.data.count.formatted() + " bytes")
                        }
                    }
                }
            }
            .folioForm().navigationTitle("Regenerate reply").navigationBarTitleDisplayMode(.inline)
            .privacySensitive()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    if let issue { Text(verbatim: issue).foregroundStyle(Ink.ember) }
                    if needsApproval {
                        Toggle("Approve these attachments or sensitive details once", isOn: $approveSensitive)
                            .font(.subheadline)
                    }
                    Text("Your provider may charge for another answer. You can swipe or compare answers.")
                        .font(.footnote).foregroundStyle(Ink.muted)
                    Button {
                        guard !submitted else { return }
                        do {
                            try studio.regenerate(entry.id, approved: activeRequest, approveSensitive: needsApproval && approveSensitive)
                            submitted = true
                            dismiss()
                        } catch { issue = error.localizedDescription }
                    } label: {
                        ActionLabel(title: "Approve and regenerate", icon: "arrow.clockwise", filled: true)
                    }
                    .accessibilityIdentifier("confirm-regenerate")
                    .disabled(submitted || studio.working != nil || (needsApproval && !approveSensitive))
                }.padding(16).background(Ink.canvas)
            }
        }
    }
}
