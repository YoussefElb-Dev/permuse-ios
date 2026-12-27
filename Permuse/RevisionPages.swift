import SwiftUI

/// Each page reads from an independent transcript. Swiping never changes either transcript.
struct RevisionPages: View {
    @EnvironmentObject var studio: Studio
    let current: ChatThread
    let threads: [ChatThread]
    let open: (UUID) -> Void
    @State private var selection: UUID?
    private struct Page: Identifiable { let id: UUID; let title: String; let prompt: String; let answer: String? }
    private var pages: [Page] {
        guard studio.canAccess(current.project) else {return []}
        let parent: ChatThread; let anchor: UUID
        if current.isRevision == true, let p = threads.first(where:{$0.id == current.parent}), let entry = current.forkEntry { parent=p; anchor=entry }
        else if let child=threads.first(where:{$0.parent == current.id && $0.isRevision == true}),let entry=child.forkEntry { parent=current;anchor=entry }
        else {return []}
        guard let idx=parent.messages.firstIndex(where:{$0.id == anchor}) else{return []}
        let siblings=threads.filter{$0.parent == parent.id && $0.forkEntry == anchor && $0.isRevision == true}.reversed()
        return ([parent]+Array(siblings)).enumerated().map { n,t in
            let q=t.messages.indices.contains(idx) ? t.messages[idx].text : (t.sharedText ?? "Draft revision")
            let r=t.messages.indices.contains(idx+1) && t.messages[idx+1].role == .assistant ? t.messages[idx+1].text : nil
            return Page(id:t.id,title:n==0 ? "Original" : "Revision \(n)",prompt:q,answer:r)
        }
    }
    var body: some View {
        let cards=pages
        if cards.isEmpty {
            ContentUnavailableView("No revisions yet", systemImage: "doc.on.doc", description: Text("Long-press a question and choose Edit and resend.")).canvas()
        } else {
            TabView(selection: $selection) {
                ForEach(cards) { page in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            Text(page.title).font(.system(.title, design: .default)).accessibilityAddTraits(.isHeader)
                            VStack(alignment: .leading, spacing: 5) {
                                Kicker("Question")
                                Text(verbatim: page.prompt)
                            }
                            Divider()
                            VStack(alignment: .leading, spacing: 5) {
                                Kicker("Reply")
                                Text(verbatim: page.answer ?? "No reply yet").textSelection(.enabled)
                            }
                            Button("Open this version") { open(page.id) }.frame(minHeight: 44).tint(Ink.accent)
                        }.frame(maxWidth: 640, alignment: .leading).padding().padding(.bottom, 32).frame(maxWidth: .infinity)
                    }.tag(Optional(page.id))
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always)).indexViewStyle(.page(backgroundDisplayMode: .always))
            .canvas().onAppear { selection = current.id }
        }
    }
}
