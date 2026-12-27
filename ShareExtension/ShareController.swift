import UIKit
import Social
import UniformTypeIdentifiers

final class ShareController: SLComposeServiceViewController {
    private struct Attachment {
        let provider: NSItemProvider
        let type: String

        init?(provider: NSItemProvider) {
            let types = provider.registeredTypeIdentifiers
            let fileTypes = provider.registeredTypeIdentifiers(fileOptions: .openInPlace)
            let fileURL = provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
            let primary = types.first.flatMap { UTType($0) }
            // Some document providers also advertise a text preview or a web link.
            if !fileURL && fileTypes.isEmpty {
                let named = provider.suggestedName?.isEmpty == false
                let namedPayload = named && types.contains { id in
                    guard let type = UTType(id) else { return true }
                    return !type.conforms(to: .url) && !type.conforms(to: .text)
                }
                if primary?.conforms(to: .url) == true && !namedPayload { return nil }
                if primary?.conforms(to: .text) == true,
                   provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                   !named || (!namedPayload && provider.hasItemConformingToTypeIdentifier(UTType.url.identifier)) { return nil }
            }
            let contentType = (fileTypes + types).first { UTType($0)?.conforms(to: .url) != true }
            guard let type = contentType ?? (fileURL ? UTType.fileURL.identifier : nil) else { return nil }
            self.provider = provider
            self.type = type // Keep even an unknown provider-defined type.
        }

        func save() async throws {
            let name = provider.suggestedName
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                provider.loadFileRepresentation(forTypeIdentifier: type) { url, error in
                    do {
                        if let error { throw error }
                        guard let url else { throw SharedInbox.Failure.notAFile }
                        try SharedInbox.saveFile(at: url, suggestedName: name)
                        continuation.resume()
                    } catch { continuation.resume(throwing: error) }
                }
            }
        }
    }

    private var files: [Attachment] = []
    private var includesDraft = true
    private var ready = false
    private var posting = false
    private var draftText: String { includesDraft ? (contentText ?? "") : "" }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.tintColor = .white
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        var drafts: [NSItemProvider] = []
        for provider in providers {
            if let file = Attachment(provider: provider) { files.append(file) } else { drafts.append(provider) }
        }
        title = files.isEmpty ? "Save a Permuse draft" : "Save to Permuse"
        includesDraft = files.isEmpty || !drafts.isEmpty
        if !includesDraft {
            textView.text = "Open Chat tools in Permuse to attach a shared photo or import files."
            textView.isEditable = false
        }
        for type in [UTType.plainText, .url] {
            guard let item = drafts.first(where: { $0.hasItemConformingToTypeIdentifier(type.identifier) }) else { continue }
            item.loadItem(forTypeIdentifier: type.identifier, options: nil) { [weak self] value, _ in
                let text = (value as? String) ?? (value as? URL)?.absoluteString
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.textView.text = text ?? ""
                    self.ready = true
                    self.validateContent()
                }
            }
            return
        }
        ready = true
        validateContent()
    }

    override func isContentValid() -> Bool {
        let text = draftText
        return ready && !posting && (!files.isEmpty || !text.isEmpty) && text.utf8.count <= 100_000
    }

    override func didSelectPost() {
        guard isContentValid() else { return }
        let text = draftText
        posting = true
        textView.isEditable = false
        validateContent()
        Task {
            var remaining: [Attachment] = [], errors: [String] = []
            for file in files {
                do { try await file.save() }
                catch {
                    remaining.append(file)
                    errors.append((file.provider.suggestedName ?? "Shared file") + ": " + error.localizedDescription)
                }
            }
            let saved = files.count - remaining.count
            files = remaining // Retry only the attachments that failed.
            if errors.isEmpty, !text.isEmpty {
                do { try SharedInbox.save(text) } catch { errors.append(error.localizedDescription) }
            }
            if errors.isEmpty {
                extensionContext?.completeRequest(returningItems: nil)
            } else {
                posting = false
                textView.isEditable = includesDraft
                validateContent()
                if saved > 0 { errors.append("Already saved to Permuse: \(saved) file(s).") }
                let alert = UIAlertController(title: "Could not finish sharing", message: errors.joined(separator: "\n"), preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "OK", style: .default))
                present(alert, animated: true)
            }
        }
    }
}
