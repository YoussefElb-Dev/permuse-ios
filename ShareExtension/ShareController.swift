import UIKit
import Social
import UniformTypeIdentifiers

final class ShareController: SLComposeServiceViewController {
    private var ready = false
    override func viewDidLoad() {
        super.viewDidLoad(); title = "Save a Permuse draft"
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        for type in [UTType.plainText, .url] {
            guard let item = providers.first(where: { $0.hasItemConformingToTypeIdentifier(type.identifier) }) else { continue }
            item.loadItem(forTypeIdentifier:type.identifier,options:nil) { [weak self] value,_ in
                let text = (value as? String) ?? (value as? URL)?.absoluteString
                DispatchQueue.main.async { guard let self else { return }; self.textView.text = text ?? ""; self.ready = true; self.validateContent() }
            }; return
        }; ready = true; validateContent()
    }
    override func isContentValid() -> Bool { ready && !(contentText ?? "").isEmpty && (contentText ?? "").utf8.count <= 100_000 }
    override func didSelectPost() {
        do { try SharedInbox.save(contentText ?? ""); extensionContext?.completeRequest(returningItems:nil) }
        catch { let alert = UIAlertController(title:"Draft could not be saved",message:"Check available storage and that Permuse and its extension were signed with the same App Group.",preferredStyle:.alert); alert.addAction(UIAlertAction(title:"OK",style:.default)); present(alert,animated:true) }
    }
}
