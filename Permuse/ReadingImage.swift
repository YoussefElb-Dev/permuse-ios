import SwiftUI
import UIKit

@MainActor enum ReadingImage {
    static func render(_ text: String) -> UIImage? {
        guard !text.isEmpty, text.utf8.count <= 32_000 else { return nil }
        let content = AnswerContent(text: text, entryID: nil, readingSize: .standard,
                                    style: ReadingStyle(), imageMode: true, bookmark: { _ in })
            .foregroundStyle(Ink.paper)
            .padding(28)
            .frame(width: 540, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .background(Ink.canvas)
            .environment(\.colorScheme, .dark)
            .environment(\.dynamicTypeSize, .large)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        renderer.isOpaque = true
        // Ask for the proposed size before allocating a bitmap. Never crop a long answer.
        var fits = false
        renderer.render { size, _ in
            fits = size.width <= 540 && size.height > 0 && size.height <= 4096
        }
        return fits ? renderer.uiImage : nil
    }
}

struct ReadingImagePreview: View {
    let text: String
    @Environment(\.dismiss) private var dismiss
    @State private var result: UIImage?
    @State private var finished = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                if let result {
                    let image = Image(uiImage: result)
                    ScrollView {
                        image.resizable().scaledToFit().accessibilityLabel(Text(verbatim: text))
                    }
                    Text("Review the reply for private information before sharing.")
                        .font(.footnote).foregroundStyle(Ink.muted)
                    ShareLink(item: image, preview: SharePreview("Reply", image: image)) {
                        Label("Share image", systemImage: "square.and.arrow.up").frame(minHeight: 44)
                    }
                } else if finished {
                    Text("This reply couldn’t fit in a single image. Use Copy reply instead.")
                } else {
                    ProgressView("Formatting reply…")
                }
            }
            .padding().canvas()
            .navigationTitle("Reply image").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Close") { dismiss() } }
            .task {
                guard !finished else { return }
                result = ReadingImage.render(text)
                finished = true
            }
        }
    }
}
