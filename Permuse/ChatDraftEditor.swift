import SwiftUI

/// Keep a stable viewport throughout editing. The native editor scrolls to the
/// caret and owns selection gestures; wrapping never moves the surrounding row.
struct ChatDraftEditor: View {
    @Binding var text: String
    let focused: FocusState<Bool>.Binding
    let placeholder: LocalizedStringKey
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.verticalSizeClass) private var heightClass
    @ScaledMetric(relativeTo: .body) private var lineHeight: CGFloat = 21

    private var height: CGFloat {
        let expanded = focused.wrappedValue || !text.isEmpty
        let lines: CGFloat = !expanded ? 1 : (type.isAccessibilitySize || heightClass == .compact ? 2 : 3)
        return max(38, lineHeight * lines + 16)
    }

    var body: some View {
        TextEditor(text: $text)
            .font(.body)
            .foregroundStyle(Ink.paper)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.never)
            .focused(focused)
            .frame(height: height)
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
