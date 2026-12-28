import SwiftUI

@MainActor final class ImageStudioSession: ObservableObject {
    @Published private(set) var draft = ImageStudioDraft()
    @Published private(set) var items: [ImageStudioItem] = []
    @Published private(set) var ready = false
    @Published private(set) var busy = false
    @Published private(set) var startedAt: Date?
    @Published private(set) var savedPrintID: UUID?
    @Published private(set) var status = ""
    @Published private(set) var error: String?

    private let client: ImageStudioClient
    private let didSave: @MainActor (UUID) -> Void
    private var job: Task<Void, Never>?
    private var generation = UUID()
    init(client: ImageStudioClient = ImageStudioClient(),
         didSave: @escaping @MainActor (UUID) -> Void = { ImageStudioNotifications.notify($0) }) {
        self.client = client
        self.didSave = didSave
    }

    func consumePromptSeed(from studio: Studio) -> String? {
        defer { studio.imagePromptSeed = nil }
        guard !studio.locked, !studio.ephemeral, studio.library.lastThread == studio.thread?.id else { return nil }
        return studio.imagePromptSeed
    }

    func reload(_ gallery: ImageStudioGallery) async {
        guard !busy else { return }
        let token = generation
        do {
            let entries = try await gallery.items()
            guard !Task.isCancelled, generation == token else { return }
            items = entries; ready = true; error = nil
        } catch {
            guard !Task.isCancelled, generation == token else { return }
            ready = false; report(error)
        }
    }

    @discardableResult func start(studio: Studio, providerID: UUID, recipe: ImageStudioRecipe, editPNG: Data?, gallery: ImageStudioGallery, parentID: UUID? = nil) -> Task<Void, Never>? {
        guard ready, !busy, !studio.locked, !studio.ephemeral, let provider = studio.provider(providerID) else { return nil }
        let key: String
        do { try recipe.validate(); key = try studio.vault.get(providerID) }
        catch { report(error is ImageStudioError ? error : ImageStudioError.credentials); return nil }
        let epoch = studio.privacyEpoch
        let token = UUID(), start = Date()
        generation = token; startedAt = start; busy = true; error = nil; savedPrintID = nil
        status = editPNG == nil ? "Generating image…" : "Editing image…"
        job = Task {
            defer { if generation == token { startedAt = nil; busy = false; job = nil } }
            do {
                try await gallery.checkCapacity()
                let bytes = try await client.render(base: provider.base, key: key, recipe: recipe, editPNG: editPNG)
                try Task.checkCancellation()
                guard generation == token, !studio.locked, studio.privacyEpoch == epoch, studio.provider(providerID)?.base == provider.base else {
                    throw ImageStudioError.unavailable
                }
                status = "Saving to gallery…"
                let item = try await gallery.save(bytes, recipe: recipe, providerID: providerID, providerName: provider.name, wasEdit: editPNG != nil, parentID: parentID)
                guard !Task.isCancelled, generation == token, !studio.locked, studio.privacyEpoch == epoch else {
                    // Cancel can win on the UI actor just as the atomic save finishes.
                    try? await gallery.remove(item.id); return
                }
                items.insert(item, at: 0)
                savedPrintID = item.id
                let elapsed = Duration.seconds(max(0, Date().timeIntervalSince(start)))
                status = "Saved to your gallery in \(elapsed.formatted(.time(pattern: .minuteSecond)))."
                didSave(item.id)
            } catch {
                guard !Task.isCancelled, generation == token else { return }
                report(error)
            }
        }
        return job
    }

    func cancel() {
        guard busy else { return }
        generation = UUID(); job?.cancel(); job = nil; startedAt = nil; busy = false
        status = "Cancelled on this device. The provider may still finish the request."
    }

    func suspend() {
        cancel(); generation = UUID(); items = []; ready = false; status = ""; error = nil; savedPrintID = nil; draft = ImageStudioDraft()
    }

    func remove(_ item: ImageStudioItem, from gallery: ImageStudioGallery) async {
        let token = generation
        do {
            try await gallery.remove(item.id)
            guard generation == token else { return }
            items.removeAll { $0.id == item.id }; status = "Image deleted."; error = nil; savedPrintID = nil
        } catch { if generation == token { report(error) } }
    }

    func report(_ failure: Error) {
        savedPrintID = nil
        status = ""
        if let issue = failure as? RequestPolicy.Offline { error = issue.localizedDescription }
        else if let issue = failure as? ImageStudioError { error = issue.localizedDescription }
        else if let issue = failure as? PortalError {
            switch issue {
            case .status(400), .status(422): error = "The provider rejected these settings. Check image model support, size, quality and edit compatibility."
            default: error = issue.localizedDescription
            }
        } else { error = ImageStudioError.unavailable.localizedDescription }
    }
}
