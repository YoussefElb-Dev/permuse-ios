import SwiftUI

@MainActor extension Studio {
    var activeContextSummary: ChatContextSummary? {
        guard !locked, let summary = contextSummary, let thread,
              summary.applies(to: thread, epoch: privacyEpoch, excluded: excludedTurnIDs) else { return nil }
        return summary
    }

    var contextHistory: [Entry] {
        let included = completeHistory.filter { !excludedTurnIDs.contains($0.id) }
        guard let summary = activeContextSummary else { return included }
        return [summary.reference] + included
    }

    @discardableResult func useContextSummary(_ summary: ChatContextSummary) -> Bool {
        guard !locked, working == nil, thread?.id == summary.threadID, privacyEpoch == summary.epoch,
              activeContextSummary == nil, includedHistory.starts(with: summary.source) else { return false }
        shieldApproval = nil
        excludedTurnIDs.formUnion(summary.sourceIDs)
        contextSummary = summary
        return true
    }

    func undoContextSummary() {
        guard let summary = activeContextSummary else { return }
        shieldApproval = nil
        contextSummary = nil
        // Preserve exclusions made before the summary and later changes to recent turns.
        excludedTurnIDs.subtract(summary.sourceIDs)
    }
}

/// Open the same send preview used for exact request review. The meter never
/// opens a sidecar, contacts a provider, or assumes a window for an unknown ID.
struct ChatContextMeter: View {
    @EnvironmentObject private var studio: Studio
    @AppMotion private var motion
    @AppStorage("chat.replyReserve") private var reserve = 1024
    @AppStorage("chat.contextWindows") private var limits = Data()

    var body: some View {
        if !studio.locked, !studio.ephemeral, studio.thread?.id == studio.library.lastThread,
           let provider = studio.routeProvider, let model = studio.routeModel {
            let history = studio.includedHistory
            let window = ContextWindowSettings.limit(provider: provider, model: model, data: limits)
            let plan = ContextPlan(history: history, instructions: studio.includeInstructions ? studio.turnInstructions : "",
                                   draft: studio.draft, window: window, reserve: reserve)
            let media = !studio.draftPhotos.isEmpty || studio.uploadDraft != nil || history.contains { !$0.photoIDs.isEmpty || $0.upload != nil }
            let summary = studio.activeContextSummary != nil
            let detail = label(plan: plan, media: media)
            let over = (plan.remaining ?? 0) < 0
            Button { studio.showAssistant(.preview) } label: {
                ZStack {
                    Circle().stroke(Ink.muted.opacity(window == nil ? 0.82 : 0.46), lineWidth: window == nil ? 1.6 : 2.5)
                    if let fraction = plan.fractionUsed {
                        Circle().trim(from: 0, to: CGFloat(fraction))
                            .stroke(over ? Ink.warning : Ink.accent,
                                    style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(motion.feedback, value: fraction)
                    }
                    if summary || over || window == nil {
                        Image(systemName: over ? "exclamationmark" : (summary ? "text.alignleft" : "questionmark"))
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(over ? Ink.warning : Ink.muted)
                    }
                }
                .frame(width: 18, height: 18)
                .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .disabled(studio.busyHere)
            .accessibilityLabel(summary ? "Summary active. Context estimate" : "Context estimate")
            .accessibilityValue(detail)
            .accessibilityHint(window == nil ? "Set this model’s token limit in Send preview." : "Review the text budget, earlier messages and summary.")
            .accessibilityIdentifier("chat-context-meter")
        }
    }

    private func label(plan: ContextPlan, media: Bool) -> String {
        let suffix = media ? " · text only" : ""
        if let remaining = plan.remaining {
            return "≈" + abs(remaining).formatted() + (remaining < 0 ? " over" : " tokens left") + suffix
        }
        return "≈" + plan.estimated.formatted() + " tokens used" + suffix + ". Model limit unknown."
    }
}

enum ContextWindowSettings {
    static func limit(provider: Provider, model: String, data: Data) -> Int? {
        if let reported = provider.contextWindow(model), reported > 0 { return reported }
        guard !data.isEmpty else { return nil }
        let limits = (try? JSONDecoder().decode([String: Int].self, from: data)) ?? [:]
        return limits[key(provider, model)].flatMap { (1...100_000_000).contains($0) ? $0 : nil }
    }

    static func update(provider: Provider, model: String, data: Data, value: Int?) -> Data {
        var limits = (try? JSONDecoder().decode([String: Int].self, from: data)) ?? [:]
        limits[key(provider, model)] = value
        return (try? JSONEncoder().encode(limits)) ?? data
    }

    private static func key(_ provider: Provider, _ model: String) -> String {
        provider.id.uuidString + ":" + model
    }
}

struct ManualContextWindow: View {
    let provider: Provider
    let model: String
    @Binding var limits: Data
    @State private var entry = ""
    private var current: Int? { ContextWindowSettings.limit(provider: provider, model: model, data: limits) }
    var body: some View {
        DisclosureGroup(current.map { "Custom window · " + $0.formatted() + " tokens" } ?? "Set this model’s context window") {
            Text("This provider did not report a context window. Enter the token limit for this model to see estimated space remaining.")
                .font(.footnote).foregroundStyle(Ink.muted)
            TextField("Token limit", text: $entry)
                .keyboardType(.numberPad).accessibilityIdentifier("context-window-input")
            Button("Save token limit") {
                limits = ContextWindowSettings.update(provider: provider, model: model, data: limits, value: Int(entry))
            }
            .disabled(!(1...100_000_000).contains(Int(entry) ?? 0))
            if current != nil {
                Button("Clear custom limit") {
                    entry = ""
                    limits = ContextWindowSettings.update(provider: provider, model: model, data: limits, value: nil)
                }
            }
        }
        .onAppear { if let current { entry = String(current) } }
    }
}
