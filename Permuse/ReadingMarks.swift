import SwiftUI

// Local annotations are separate from Library, exports and provider requests. Branches can
// share entry IDs; scope by conversation too, and never persist model or project names.
struct ReadingMarks: Codable {
    enum Vote: String, Codable { case helpful, unhelpful }
    struct Count { var helpful = 0, unhelpful = 0 }
    private var votes: [UUID: [UUID: Vote]] = [:]
    private(set) var milestones: [UUID: Set<UUID>] = [:]

    func vote(thread: UUID, entry: UUID) -> Vote? { votes[thread]?[entry] }

    mutating func rate(_ vote: Vote?, thread: UUID, entry: UUID) {
        votes[thread, default: [:]][entry] = vote
        if votes[thread]?.isEmpty == true { votes[thread] = nil }
    }

    mutating func toggle(thread: UUID, entry: UUID) {
        if milestones[thread, default: []].remove(entry) == nil {
            milestones[thread, default: []].insert(entry)
        }
        if milestones[thread]?.isEmpty == true { milestones[thread] = nil }
    }

    mutating func clearRatings() { votes.removeAll() }

    func stats(in visible: [ChatThread]) -> [String: Count] {
        var result: [String: Count] = [:]
        for thread in visible {
            guard let ratings = votes[thread.id] else { continue }
            for entry in thread.messages where entry.role == .assistant && entry.state == .complete {
                guard let vote = ratings[entry.id] else { continue }
                let model = entry.model ?? thread.route.model
                switch vote {
                case .helpful: result[model, default: Count()].helpful += 1
                case .unhelpful: result[model, default: Count()].unhelpful += 1
                }
            }
        }
        return result
    }
}

@MainActor final class ReadingMarkStore: ObservableObject {
    private let key = "chat.privateReadingMarks"
    @Published private(set) var marks: ReadingMarks

    init() {
        let data = UserDefaults.standard.data(forKey: key) ?? Data()
        marks = (try? JSONDecoder().decode(ReadingMarks.self, from: data)) ?? ReadingMarks()
    }

    func update(_ studio: Studio, threadID: UUID, _ edit: (inout ReadingMarks) -> Void) {
        guard !studio.ephemeral, !studio.locked, studio.thread?.id == threadID else { return }
        edit(&marks)
        UserDefaults.standard.set(try? JSONEncoder().encode(marks), forKey: key)
    }
}

struct ReadingRatingMenu: View {
    let threadID: UUID
    let entryID: UUID
    @ObservedObject var store: ReadingMarkStore
    @EnvironmentObject private var studio: Studio

    var body: some View {
        let vote = store.marks.vote(thread: threadID, entry: entryID)
        Menu {
            Button("Helpful", systemImage: vote == .helpful ? "hand.thumbsup.fill" : "hand.thumbsup") { rate(.helpful) }
            Button("Not helpful", systemImage: vote == .unhelpful ? "hand.thumbsdown.fill" : "hand.thumbsdown") { rate(.unhelpful) }
            if vote != nil { Button("Remove rating") { rate(nil) } }
        } label: { Label("Rate privately", systemImage: "hand.thumbsup") }
    }

    private func rate(_ vote: ReadingMarks.Vote?) {
        store.update(studio, threadID: threadID) { $0.rate(vote, thread: threadID, entry: entryID) }
    }
}

struct ModelRatings: View {
    @ObservedObject var store: ReadingMarkStore
    @EnvironmentObject private var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var confirmClear = false

    var body: some View {
        NavigationStack {
            let stats = store.marks.stats(in: studio.locked || studio.ephemeral ? [] : studio.visibleThreads)
            List {
                Section {
                    Text("Ratings stay on this device. Only accessible conversations count. Rate a completed reply from its message menu.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if stats.isEmpty { Text("No ratings yet") }
                ForEach(stats.keys.sorted(), id: \.self) { model in
                    if let count = stats[model] {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(verbatim: model).font(.headline)
                            Text("\(count.helpful) helpful · \(count.unhelpful) not helpful").font(.subheadline).monospacedDigit()
                        }.accessibilityElement(children: .combine)
                    }
                }
                Button("Clear all ratings", role: .destructive) { confirmClear = true }
                    .confirmationDialog("Clear all ratings, including locked conversations?", isPresented: $confirmClear, titleVisibility: .visible) {
                        Button("Clear all ratings", role: .destructive) {
                            if let id = studio.thread?.id { store.update(studio, threadID: id) { $0.clearRatings() } }
                        }
                    }
            }
            .folioForm().navigationTitle("Model ratings").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}
