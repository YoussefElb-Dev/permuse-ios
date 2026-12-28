import SwiftUI

/// A hidden, bounded text sample sizes the native editor without observing its
/// scroll offset or replacing it during selection. The toolbar stays anchored
/// at the keyboard while the text grows upward, then the editor scrolls.
struct ChatDraftEditor: View {
    @Binding var text: String
    let focused: FocusState<Bool>.Binding
    let placeholder: LocalizedStringKey
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.verticalSizeClass) private var heightClass
    @ScaledMetric(relativeTo: .body) private var lineHeight: CGFloat = 21

    private var height: CGFloat { max(44, lineHeight + 16) }
    private var lines: Int { heightClass == .compact || type.isAccessibilitySize ? 1 : 3 }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.frame(height: height)
            if lines > 1 {
                // The zero-width space accounts for a final newline, including
                // a just-inserted blank line. Never lay out the full long draft twice.
                Text(verbatim: String(text.prefix(384)) + "\u{200B}")
                    .lineLimit(lines)
                    .font(.body).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 5).padding(.vertical, 8)
                    .hidden().accessibilityHidden(true).allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .overlay(alignment: .topLeading) {
            TextEditor(text: $text)
                .font(.body).foregroundStyle(Ink.paper)
                .scrollContentBackground(.hidden)
                .scrollDismissesKeyboard(.never)
                .focused(focused)
                .accessibilityLabel("Message")
                .accessibilityIdentifier("composer")
            if text.isEmpty {
                ViewThatFits(in: .horizontal) {
                    Text(placeholder).fixedSize()
                    Text("Message").fixedSize()
                    Text("Ask…")
                }
                .font(.body).foregroundStyle(Ink.muted).lineLimit(1)
                .padding(.horizontal, 5).padding(.top, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }
}
