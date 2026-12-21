import SwiftUI
import UIKit

enum AsideSelection {
    static func extract(_ text: String, range: NSRange) -> String? {
        guard range.location != NSNotFound, range.length > 0, let bounds = Range(range, in: text) else { return nil }
        let passage = String(text[bounds])
        return passage.contains(where: { !$0.isWhitespace }) ? passage : nil
    }

    static func prompt(selection: String, question: String) -> String {
        "Selected passage:\n\(selection)\n\n\(question)"
    }

    // The current conversation can be pinned to a different model from the new-chat default.
    @MainActor static func session(from studio: Studio, sourceID: UUID) -> Studio? {
        guard !studio.locked, let thread = studio.thread, thread.id == sourceID,
              studio.routeProvider != nil else { return nil }
        let session = studio.temporary()
        let route = thread.route
        guard session.ephemeral else { return nil }
        do { try session.useModel(route.model, provider: route.providerID, manual: true) }
        catch { return nil }
        guard session.routeProvider?.id == route.providerID, session.routeModel == route.model else { return nil }
        session.includeInstructions = false
        return session
    }
}

struct ReadingAside: View {
    let sourceID: UUID
    let text: String
    @EnvironmentObject private var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var passage: String?
    @State private var confirmed: String?
    @State private var session: Studio?
    @State private var unavailable = false

    var body: some View {
        NavigationStack {
            Group {
                if let session, let confirmed {
                    AsideChat(selection: confirmed, session: session)
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Highlight the part of this reply you want to ask about. Nothing is sent yet.")
                            .font(.subheadline).foregroundStyle(Ink.muted)
                        PassagePicker(text: text, passage: $passage)
                        if unavailable { Text("The original provider or model is unavailable.").foregroundStyle(Ink.accent) }
                        Button {
                            guard let passage else { return }
                            confirmed = passage
                            session = AsideSelection.session(from: studio, sourceID: sourceID)
                            unavailable = session == nil
                        } label: { ActionLabel(title: "Use selection", icon: "text.quote", filled: true) }
                        .disabled(passage == nil)
                        .accessibilityIdentifier("aside-selection")
                    }
                }
            }
            .padding().canvas()
            .navigationTitle("Ask Aside").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .onDisappear { session?.stop() }
    }
}

// SwiftUI Text selection doesn't expose its range on iOS 17. Never use the clipboard as a bridge.
private struct PassagePicker: UIViewRepresentable {
    let text: String
    @Binding var passage: String?

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.adjustsFontForContentSizeCategory = true
        view.font = .preferredFont(forTextStyle: .body)
        view.backgroundColor = .clear
        view.textColor = .label
        view.text = text
        view.delegate = context.coordinator
        view.accessibilityHint = "Select text to ask a separate question about it."
        view.accessibilityIdentifier = "aside-passage"
        return view
    }

    func updateUIView(_ uiView: UITextView, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(passage: $passage) }

    final class Coordinator: NSObject, UITextViewDelegate {
        let passage: Binding<String?>
        init(passage: Binding<String?>) { self.passage = passage }
        func textViewDidChangeSelection(_ textView: UITextView) {
            passage.wrappedValue = AsideSelection.extract(textView.text, range: textView.selectedRange)
        }
    }
}

private struct AsideChat: View {
    let selection: String
    @ObservedObject var session: Studio
    @State private var question = ""
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: "\(session.routeProvider?.name ?? "") · \(session.routeModel ?? "")")
                .font(.subheadline.bold())
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Only the selection and this side chat go to this provider. Closing discards the chat here. Provider retention still applies.")
                            .font(.footnote).foregroundStyle(Ink.muted)
                        if session.thread == nil {
                            Text(verbatim: selection).padding(12).panel(Ink.raised, radius: 12)
                        }
                        ForEach(session.thread?.messages ?? []) { message in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(message.role == .user ? "You" : "Assistant").font(.caption.bold()).foregroundStyle(Ink.accent)
                                if message.state == .writing && message.text.isEmpty { Waiting() }
                                Text(verbatim: message.text).textSelection(.enabled)
                                if let note = message.note { Text(verbatim: note).font(.footnote).foregroundStyle(Ink.muted) }
                            }
                        }
                        if let notice = session.notice { Text(verbatim: notice).foregroundStyle(Ink.accent) }
                        Color.clear.frame(height: 1).id("end").accessibilityHidden(true)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: session.thread?.messages.last?.id) { _, _ in
                    if !voiceOver { proxy.scrollTo("end", anchor: .bottom) }
                }
            }
            HStack(alignment: .bottom) {
                TextField("Ask about this passage…", text: $question, axis: .vertical)
                    .textFieldStyle(.roundedBorder).lineLimit(1...4).accessibilityLabel("Aside question")
                if session.working != nil {
                    Button("Stop") { session.stop() }.frame(minHeight: 44)
                } else {
                    Button("Send", action: send).frame(minHeight: 44)
                        .disabled(!question.contains(where: { !$0.isWhitespace }))
                }
            }
        }
    }

    private func send() {
        guard session.ephemeral, session.working == nil else { return }
        session.notice = nil
        session.draft = session.thread == nil ? AsideSelection.prompt(selection: selection, question: question) : question
        session.send()
        if session.draft.isEmpty { question = "" }
    }
}
