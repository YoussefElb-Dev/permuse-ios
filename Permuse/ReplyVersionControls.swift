import SwiftUI

struct ReplyVersionControls: View {
    @EnvironmentObject private var studio: Studio
    let entry: Entry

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
            }
        }
        .buttonStyle(Press()).font(.caption.weight(.medium)).foregroundStyle(Ink.muted)
        .disabled(studio.working != nil)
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

private struct RegenerationReview: View {
    @EnvironmentObject private var studio: Studio
    @Environment(\.dismiss) private var dismiss
    let entry: Entry
    let request: Studio.ReviewedSend
    @State private var issue: String?
    @State private var submitted = false
    @AppStorage("privacy.shield") private var shield = false
    @State private var approveSensitive = false

    var body: some View {
        let needsApproval = shield && request.turns.contains { !$0.images.isEmpty || $0.file != nil || Shield.contains($0.content) }
        NavigationStack {
            List {
                Section("Destination") {
                    Text(verbatim: request.provider.base)
                    Text(verbatim: request.model)
                    if entry.replyScope == nil {
                        Text("The original context is unknown. Only the last prompt and its attachments will be sent.")
                    } else if entry.replyScope?.condensed == true {
                        Text("The previous one-time summary and the messages it replaced are omitted.")
                    }
                    Text("Review the request below. Your draft stays here. No live location will be added.")
                        .font(.footnote).foregroundStyle(Ink.muted)
                }
                ForEach(request.turns.indices, id: \.self) { index in
                    let turn = request.turns[index]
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
                    Text("Your provider may charge for another answer. You can swipe between answers.")
                        .font(.footnote).foregroundStyle(Ink.muted)
                    Button {
                        guard !submitted else { return }
                        do {
                            try studio.regenerate(entry.id, approved: request, approveSensitive: needsApproval && approveSensitive)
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
