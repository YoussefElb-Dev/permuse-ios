import SwiftUI

struct CompressionReview: View {
    @EnvironmentObject private var studio: Studio
    let history: [Entry]
    let threadID: UUID
    let epoch: Int

    var body: some View {
        NavigationLink {
            SummaryEditor(history: history, threadID: threadID, epoch: epoch)
        } label: {
            Label("Summarize earlier messages", systemImage: "text.alignleft")
        }.disabled(studio.working != nil).accessibilityIdentifier("review-context-summary")
    }
}

private struct SummaryEditor: View {
    @EnvironmentObject private var studio: Studio
    @Environment(\.dismiss) private var dismiss
    let history: [Entry]
    let threadID: UUID
    let epoch: Int
    let maximum: Int
    @State private var keep: Int
    @State private var original: String?
    @State private var text = ""
    @State private var issue: String?

    init(history: [Entry], threadID: UUID, epoch: Int) {
        self.history = history
        self.threadID = threadID
        self.epoch = epoch
        let available = max(1, history.filter { $0.role == .user }.count - 1)
        maximum = available
        _keep = State(initialValue: min(3, available))
    }

    var body: some View {
        let plan = ContextPlan(history: history, instructions: "", draft: "", window: nil, reserve: 0, keeping: keep)
        let source = plan.older
        let summary = ChatContextSummary(threadID: threadID, epoch: epoch, source: source, text: text)
        Form {
            Section {
                Stepper(keep == 1 ? "Keep last exchange" : "Keep last \(keep) exchanges", value: $keep, in: 1...maximum)
                    .disabled(original == nil || original != text)
                if original != nil && original != text {
                    Button("Reset edits to change range") { text = original ?? "" }
                }
                Text("Replaces \(source.count) earlier messages for the next send only. Their photos and files will be omitted. Your saved chat and draft stay unchanged.")
                    .font(.footnote).foregroundStyle(Ink.muted)
            }
            Section {
                if original == nil {
                    ProgressView("Selecting excerpts on this iPhone…")
                } else {
                    TextEditor(text: $text).frame(minHeight: 200)
                        .accessibilityLabel("Edit summary").accessibilityIdentifier("context-summary-editor")
                    if let summary {
                        let condensed = [summary.reference] + Array(history.dropFirst(source.count))
                        let after = ContextPlan(history: condensed, instructions: "", draft: "", window: nil, reserve: 0)
                        let saved = plan.estimated - after.estimated
                        Text(saved > 0 ? "About \(saved.formatted()) fewer text tokens" : "This summary does not reduce the estimated text size.")
                            .font(.subheadline).foregroundStyle(saved > 0 ? Ink.muted : Ink.ember)
                    } else {
                        Text("Enter a summary of up to 16 KB.").font(.footnote).foregroundStyle(Ink.muted)
                    }
                }
            } header: { Text("Review and edit") } footer: {
                Text("Permuse selects excerpts on this iPhone. Check for missing decisions or constraints before using them.")
            }
            Section {
                Button("Use summary for next send") {
                    guard let summary, studio.useContextSummary(summary) else {
                        issue = "The conversation changed. Go back and review it again."
                        return
                    }
                    dismiss()
                }
                .disabled(original == nil || summary == nil || studio.working != nil)
                .accessibilityIdentifier("apply-context-summary")
                if let issue { Text(verbatim: issue).font(.footnote).foregroundStyle(Ink.ember) }
            }
        }
        .folioForm()
        .navigationTitle("Chat summary").navigationBarTitleDisplayMode(.inline)
        .privacySensitive()
        .task(id: keep) {
            original = nil
            let preview = await Self.makePreview(source)
            guard !Task.isCancelled else { return }
            text = preview
            original = preview
        }
        .onChange(of: studio.privacyEpoch) { _, _ in dismiss() }
        .onChange(of: studio.library.lastThread) { _, _ in dismiss() }
    }

    nonisolated private static func makePreview(_ entries: [Entry]) async -> String {
        ChatContextSummary.excerpts(from: entries)
    }
}
