import SwiftUI

struct ReadingMoment: Identifiable {
    let id: UUID
    let number: Int
    let speaker: String
    let preview: String
    let labels: [String]

    static func timeline(_ thread: ChatThread, bookmarks: Set<UUID>, branches: Set<UUID>, milestones: Set<UUID>) -> [Self] {
        thread.messages.enumerated().map { offset, entry in
            var labels: [String] = []
            if offset == 0 { labels.append("Start") }
            if milestones.contains(entry.id) { labels.append("Milestone") }
            if bookmarks.contains(entry.id) { labels.append("Bookmark") }
            if branches.contains(entry.id) || thread.forkEntry == entry.id { labels.append("Branch") }
            if !entry.photoIDs.isEmpty || entry.upload != nil { labels.append("Attachment") }
            if entry.state == .failed { labels.append("Failed") }
            if entry.state == .stopped { labels.append("Stopped") }
            if offset == thread.messages.count - 1 { labels.append("Latest") }
            let speaker = entry.role == .user ? "You" : ModelName.display(entry.model ?? thread.route.model)
            let preview = entry.text.isEmpty ? (entry.upload?.name ?? (entry.photoIDs.isEmpty ? "No text" : "Photo")) : String(entry.text.prefix(140))
            return Self(id: entry.id, number: offset + 1, speaker: speaker, preview: preview, labels: labels)
        }
    }
}

struct ReadingTimeline: View {
    let thread: ChatThread
    let milestones: Set<UUID>
    let jump: (UUID) -> Void
    @EnvironmentObject private var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var milestonesOnly = false

    private var moments: [ReadingMoment] {
        let clips = studio.bench.clips.filter { $0.thread == thread.id }.map(\.entry)
        let branches = studio.visibleThreads.filter { $0.parent == thread.id }.compactMap(\.forkEntry)
        return ReadingMoment.timeline(thread, bookmarks: Set(clips), branches: Set(branches), milestones: milestones)
            .filter { !milestonesOnly || !$0.labels.isEmpty }
    }

    var body: some View {
        NavigationStack {
            List {
                Toggle("Milestones only", isOn: $milestonesOnly)
                ForEach(moments) { item in
                    Button {
                        guard !studio.locked, studio.thread?.id == thread.id else { return }
                        jump(item.id)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("\(item.number) · \(item.speaker)").font(.caption.bold()).foregroundStyle(Ink.muted)
                            Text(verbatim: item.preview).lineLimit(2).foregroundStyle(Ink.paper)
                            if !item.labels.isEmpty {
                                Text(item.labels.joined(separator: " · ")).font(.caption).foregroundStyle(Ink.accent)
                            }
                        }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                    .accessibilityHint("Jump to this message")
                }
            }
            .folioForm().navigationTitle("Conversation timeline").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}
