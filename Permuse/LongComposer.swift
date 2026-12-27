import SwiftUI

/// Native text interaction provides selection, Undo/Redo, and Find and Replace.
private struct DraftTextArea: UIViewRepresentable {
    @Binding var text: String
    let editor: UITextView
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: DraftTextArea
        init(_ parent: DraftTextArea) { self.parent = parent }
        func textViewDidChange(_ textView: UITextView) { parent.text = textView.text }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> UITextView {
        editor.delegate = context.coordinator; editor.text = text
        editor.backgroundColor = .clear
        editor.textColor = UIColor(Ink.paper)
        editor.tintColor = UIColor(Ink.accent)
        editor.textContainerInset = UIEdgeInsets(top: 16, left: 10, bottom: 18, right: 10)
        editor.font = .preferredFont(forTextStyle: .body); editor.adjustsFontForContentSizeCategory = true
        editor.accessibilityLabel = "Full draft"; editor.isFindInteractionEnabled = true
        return editor
    }
    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        if view.text != text { view.text = text }
    }
}

struct LongComposer: View {
    @EnvironmentObject private var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var editor = UITextView()
    @State private var naming = false
    @State private var name = ""
    @State private var feedback: String?
    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                if !studio.draftPhotos.isEmpty { DraftPhotoStrip(photos: $studio.draftPhotos) }
                DraftTextArea(text: $studio.composerText, editor: editor)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .panel(radius: 22)
                Text("\(studio.draft.split(whereSeparator: \.isWhitespace).count) words · \(studio.draft.count) characters").font(.footnote.monospacedDigit()).foregroundStyle(Ink.muted).padding(.horizontal, 8)
                if let feedback { Text(verbatim: feedback).font(.footnote) }
            }.padding(16).canvas().privacySensitive().navigationTitle("Edit draft").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { if studio.persist() { dismiss() } else { feedback = "Draft could not be saved. Keep this editor open." } } }
                ToolbarItem(placement: .topBarLeading) {
                    Menu("Edit") {
                        Button("Undo") { editor.undoManager?.undo() }.disabled(editor.undoManager?.canUndo != true)
                        Button("Redo") { editor.undoManager?.redo() }.disabled(editor.undoManager?.canRedo != true)
                        Button("Find and replace") { editor.becomeFirstResponder(); editor.findInteraction?.presentFindNavigator(showingReplace: true) }
                        if !studio.ephemeral {
                            Button("Save text as private note") { name = ""; naming = true }.disabled(studio.draft.isEmpty)
                            if !studio.composerNotes.isEmpty {
                                Menu("Add private note to draft") {
                                    ForEach(studio.composerNotes) { note in
                                        Button(note.title) {
                                            guard studio.composerNotes.contains(note) else { return }
                                            studio.draft += (studio.draft.isEmpty ? "" : "\n\n") + note.text
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .alert("Save as private note", isPresented: $naming) {
                TextField("Note title", text: $name)
                Button("Cancel", role: .cancel) {}
                Button("Save note") {
                    if studio.saveDraftAsNote(title: name) { editor.undoManager?.removeAllActions(); feedback = "Saved locally. The text is no longer in your draft." }
                    else { feedback = "The note was not saved. Your draft is unchanged." }
                }.disabled(!(1...100).contains(name.trimmingCharacters(in: .whitespacesAndNewlines).count))
            } message: { Text("Moves text out of this draft. Attachments stay in the composer. A note is never sent unless you add it to a draft.") }
        }.onChange(of: studio.privacyEpoch) { _, _ in dismiss() }
        .onChange(of: studio.library.lastThread) { _, _ in dismiss() }
    }
}
