import SwiftUI

/// Keep a stable viewport throughout editing. The native editor scrolls to the
/// caret and owns selection gestures; wrapping never moves the surrounding row.
struct ChatDraftEditor: View {
    @Binding var text: String
    let focused: FocusState<Bool>.Binding
    let placeholder: LocalizedStringKey
    @ScaledMetric(relativeTo: .body) private var lineHeight: CGFloat = 21

    // Neither focus nor draft content participates in the keyboard's layout pass.
    private var height: CGFloat { max(44, lineHeight + 16) }

    var body: some View {
        TextEditor(text: $text)
            .font(.body)
            .foregroundStyle(Ink.paper)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.never)
            .focused(focused)
            .frame(height: height)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(placeholder).font(.body).foregroundStyle(Ink.muted).lineLimit(1)
                        .padding(.horizontal, 5).padding(.top, 8)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .accessibilityLabel("Message")
            .accessibilityIdentifier("composer")
    }
}
