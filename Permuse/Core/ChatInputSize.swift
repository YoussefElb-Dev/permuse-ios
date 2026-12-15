import Foundation

/// Counts the selected text before encoding attachments or asking a provider to process it.
/// Model token limits vary; this is the app's own text transfer limit.
struct ChatInputSize {
    static let limit = 1_000_000
    let bytes: Int
    var tooLarge: Bool { bytes > Self.limit }

    init(instructions: String, history: [Entry], question: String) {
        bytes = history.reduce(instructions.utf8.count + question.utf8.count) { $0 + $1.text.utf8.count }
    }
}
