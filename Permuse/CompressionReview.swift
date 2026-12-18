import SwiftUI

struct CompressionReview: View {
    @EnvironmentObject private var studio: Studio
    let plan: ContextPlan
    @State private var summary: String
    init(plan: ContextPlan) {
        self.plan = plan
        _summary = State(initialValue: plan.digest)
    }
    var body: some View {
        DisclosureGroup("Review automatic summary") {
            Text("On-device excerpts from \(plan.older.count) earlier messages. Applying adds the edited summary to your draft and omits those messages and their attachments for this send. Your transcript stays intact.").font(.footnote)
            TextEditor(text: $summary).frame(minHeight: 150)
            Button("Use summary in draft") {
                guard !studio.locked, studio.includedHistory.starts(with: plan.older) else { return }
                studio.excludedTurnIDs.formUnion(plan.older.map(\.id))
                studio.draft = "Earlier context (reference only):\n" + summary + "\n\n" + studio.draft
            }.disabled(summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || studio.working != nil)
        }
    }
}
