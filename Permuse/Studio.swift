import Foundation
import SwiftUI
import UIKit

@MainActor final class Studio: ObservableObject {
    enum Tab: Hashable { case chat, library, providers }
    @Published private(set) var library: Library
    @Published var tab: Tab = .chat
    @Published private(set) var working: UUID?
    @Published private(set) var scanning = Set<UUID>()
    @Published private(set) var discoveryNotes: [UUID:String] = [:]
    @Published var notice: String?
    @Published private(set) var locked: Bool
    @Published private(set) var recoveryNeeded: Bool
    @Published var draft = ""
    @Published private(set) var draftImages: [ImageAttachment] = []
    private var drafts: [String:String] = [:]
    private var imageDrafts: [String:[ImageAttachment]] = [:]
    private let disk: ShelfDisk, vault: TokenVault, client: PortalServing
    private var jobs: [UUID:Task<Void,Never>] = [:], generations: [UUID:UUID] = [:], checkedThisSession = Set<UUID>()
    private var response: Task<Void,Never>?, ticket: UUID?, lastWrite = Date.distantPast
    private var flushTask: Task<Void,Never>?, buffer = ""

    init(disk: ShelfDisk = .standard(), vault: TokenVault = KeychainVault(), client: PortalServing = PortalClient()) {
        self.disk = disk; self.vault = vault; self.client = client
        do { library = try disk.read(); locked = false; recoveryNeeded = false }
        catch is ShelfDisk.CorruptLibrary { library = Library(); locked = false; recoveryNeeded = true }
        catch { library = Library(); locked = true; recoveryNeeded = false }
    }
    func reload() {
        guard locked || recoveryNeeded else { return }
        do { library = try disk.read(); locked = false; recoveryNeeded = false; refreshStale() }
        catch is ShelfDisk.CorruptLibrary { locked = false; recoveryNeeded = true }
        catch { notice = "Library unavailable. Unlock the device and try again. Your saved file has not been overwritten." }
    }
    func recoverCorruptLibrary() {
        guard recoveryNeeded else { return }
        do {
            _ = try disk.preserveCorruptFile()
            try disk.save(Library())
            library = Library(); locked = false; recoveryNeeded = false; drafts.removeAll(); imageDrafts.removeAll(); draft = ""; draftImages = []
            notice = "The damaged library was copied to a recovery file. Permuse is ready with an empty library."
        } catch { notice = "Could not preserve and replace the damaged library. The original file is unchanged. Check device storage and try again." }
    }
    var thread: ChatThread? { library.threads.first { $0.id == library.lastThread } }
    var routeProvider: Provider? { provider(thread?.route.providerID ?? library.chosen) }
    var routeModel: String? { thread?.route.model ?? routeProvider?.selected }
    func provider(_ id: UUID?) -> Provider? { library.providers.first { $0.id == id } }
    var busyHere: Bool { working != nil && working == library.lastThread }
    var canSend: Bool {
        !locked && !recoveryNeeded && working == nil && routeProvider != nil && routeModel != nil &&
        (!draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || !draftImages.isEmpty) && draftImages.count <= ImageAttachment.maxPerTurn
    }
    func addDraftImage(_ image: ImageAttachment) throws {
        guard !locked, !recoveryNeeded else { throw LocalFailure("The local library is unavailable.") }
        guard image.mimeType == "image/jpeg", !image.data.isEmpty, image.data.count <= ImageAttachment.maxBytes else { throw LocalFailure("Choose a JPEG image under 1 MB after compression.") }
        guard draftImages.count < ImageAttachment.maxPerTurn else { throw LocalFailure("A message can include up to four images.") }
        draftImages.append(image)
    }
    func removeDraftImage(_ id: UUID) { draftImages.removeAll { $0.id == id } }
    @discardableResult private func persist() -> Bool {
        guard !locked, !recoveryNeeded else { return false }
        do { try disk.save(library); lastWrite = Date(); return true }
        catch { notice = "Could not save the library. Your changes are still in memory. Check device storage and unlock the phone before closing Permuse."; return false }
    }
    func checkpoint() { guard !locked, !recoveryNeeded else { return }; flushBuffer(); persist() }
    func refreshStale() {
        guard !locked, !recoveryNeeded else { return }
        for p in library.providers where !checkedThisSession.contains(p.id) && (p.checked ?? .distantPast).timeIntervalSinceNow < -86400 { refresh(p.id) }
    }
    func saveProvider(existing: UUID?, name raw: String, base: String, key: String?, manual: String, stream: Bool) throws -> UUID {
        guard !locked, !recoveryNeeded else { throw LocalFailure("The local library is unavailable.") }
        let name = raw.trimmingCharacters(in:.whitespacesAndNewlines), url = try Endpoint.base(base)
        guard !name.isEmpty, name.count <= 80 else { throw LocalFailure("Give this provider a name of up to 80 characters.") }
        let model = try validModel(manual, allowEmpty:true)
        if let key { guard key.count <= 8192, !key.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { throw LocalFailure("The key contains a line break or is too long.") } }
        if let existing, provider(existing) == nil { throw LocalFailure("This provider was removed. Add a new provider instead.") }
        var part = provider(existing) ?? Provider(name:name,base:url.absoluteString)
        guard part.base == url.absoluteString else { throw LocalFailure("Add a new provider to change the destination URL.") }
        let oldLibrary = library
        let previousKey: String?
        if key != nil { previousKey = try vault.get(part.id) } else { previousKey = nil }
        if let key { try vault.set(key.trimmingCharacters(in:.whitespaces),for:part.id) }
        part.name = name; part.stream = stream; if !model.isEmpty { part.useManual(model) }
        if let i = library.providers.firstIndex(where: { $0.id == part.id }) { library.providers[i] = part } else { library.providers.append(part) }
        if library.chosen == nil { library.chosen = part.id }
        guard persist() else {
            library = oldLibrary
            if let previousKey {
                do { try vault.set(previousKey, for: part.id) }
                catch { throw LocalFailure("The provider settings could not be saved and its stored key could not be restored. Unlock the device and re-enter the key in this editor before saving again.") }
            }
            throw LocalFailure("The library could not be saved. The provider settings were kept. Check storage and try again.")
        }
        refresh(part.id); return part.id
    }
    private func validModel(_ raw: String, allowEmpty: Bool = false) throws -> String {
        let v = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard (allowEmpty || !v.isEmpty), v.count <= 512, !v.contains(where: { $0.isWhitespace || $0.isNewline }) else { throw LocalFailure("Enter the provider’s exact model ID, without spaces (up to 512 characters).") }; return v
    }
    func useModel(_ raw: String, provider id: UUID, manual: Bool = false) throws {
        guard !locked, !recoveryNeeded, let i = library.providers.firstIndex(where: { $0.id == id }) else { throw LocalFailure("This provider is unavailable. Choose another provider.") }
        let value = try validModel(raw)
        let oldLibrary = library
        if manual { library.providers[i].useManual(value) } else {
            guard library.providers[i].models.contains(value) else { throw LocalFailure("This model is no longer listed. Refresh the catalog or enter its ID manually.") }
            library.providers[i].selected = value
        }
        library.chosen = id
        if !persist() { library = oldLibrary; throw LocalFailure("The model choice could not be saved. Check device storage and try again.") }
    }
    func useProvider(_ id: UUID) {
        guard !locked, !recoveryNeeded, provider(id) != nil else { return }
        let oldLibrary = library
        library.chosen = id
        if !persist() { library = oldLibrary }
    }
    func refresh(_ id: UUID) {
        guard !locked, !recoveryNeeded, let p = provider(id) else { return }; jobs[id]?.cancel()
        let gen = UUID(); generations[id] = gen; scanning.insert(id); checkedThisSession.insert(id); discoveryNotes[id] = nil
        jobs[id] = Task { [weak self] in
            guard let self else { return }
            do {
                let models = try await client.discover(base:Endpoint.base(p.base),key:vault.get(id)); try Task.checkCancellation()
                guard generations[id] == gen, let i = library.providers.firstIndex(where: { $0.id == id }) else { return }
                let oldLibrary = library
                library.providers[i].updateCatalog(models)
                if !persist() { library = oldLibrary; discoveryNotes[id] = "Could not save the refreshed model catalog." }
            } catch {
                guard !Task.isCancelled, generations[id] == gen else { return }; discoveryNotes[id] = safe(error)
            }
            if generations[id] == gen { scanning.remove(id); jobs[id] = nil }
        }
    }
    func deleteProvider(_ id: UUID) throws {
        guard !locked, !recoveryNeeded, provider(id) != nil else { throw LocalFailure("This provider is unavailable.") }
        let oldLibrary = library
        let previousKey = try vault.get(id)
        try vault.remove(id)
        jobs[id]?.cancel()
        jobs[id] = nil
        generations[id] = nil
        scanning.remove(id)
        discoveryNotes[id] = nil
        library.providers.removeAll { $0.id == id }
        if library.chosen == id { library.chosen = library.providers.first?.id }
        guard persist() else {
            library = oldLibrary
            if !previousKey.isEmpty {
                do { try vault.set(previousKey,for:id) }
                catch { throw LocalFailure("The provider profile was kept, but its key could not be restored. Unlock the device and re-enter its key.") }
            }
            throw LocalFailure("The library could not be saved. The provider was kept.")
        }
        if let w = working, library.threads.first(where: { $0.id == w })?.route.providerID == id { stop() }
    }
    private var draftKey: String { library.lastThread?.uuidString ?? "new" }
    func open(_ id: UUID?) {
        guard !locked, !recoveryNeeded, id == nil || library.threads.contains(where:{ $0.id == id }) else { return }
        drafts[draftKey] = draft
        imageDrafts[draftKey] = draftImages
        library.lastThread = id
        draft = drafts[draftKey] ?? ""
        draftImages = imageDrafts[draftKey] ?? []
        tab = .chat
        persist()
    }
    func newChat() { open(nil) }
    func rename(_ id: UUID, to raw: String) {
        guard !locked, !recoveryNeeded else { return }
        let t = raw.trimmingCharacters(in:.whitespacesAndNewlines); guard !t.isEmpty, let i = library.threads.firstIndex(where: { $0.id == id }) else { return }
        let oldLibrary = library
        library.threads[i].title = String(t.prefix(100))
        if !persist() { library = oldLibrary }
    }
    func deleteThread(_ id: UUID) {
        guard !locked, !recoveryNeeded else { return }
        if working == id { stop() }
        let oldLibrary = library
        library.threads.removeAll { $0.id == id }
        let removedDraft = drafts.removeValue(forKey:id.uuidString), removedImages = imageDrafts.removeValue(forKey:id.uuidString)
        if library.lastThread == id { library.lastThread = nil }
        if !persist() { library = oldLibrary; if let removedDraft { drafts[id.uuidString] = removedDraft }; if let removedImages { imageDrafts[id.uuidString] = removedImages }; notice = "Could not delete this conversation because the library could not be saved."; return }
        if oldLibrary.lastThread == id {
            draft = drafts["new"] ?? ""
            draftImages = imageDrafts["new"] ?? []
        }
    }
    func send() {
        guard canSend, let p = routeProvider, let model = routeModel else { return }
        let question = draft.trimmingCharacters(in:.whitespacesAndNewlines)
        guard question.utf8.count <= 100_000 else { notice = "Please shorten this message to 100 KB or less."; return }
        let key: String, base: URL
        let context = (thread?.context ?? []) + [Turn(role:.user, content:question, images:draftImages)]
        do {
            key = try vault.get(p.id)
            base = try Endpoint.base(p.base)
            _ = try Wire.chat(base:base, key:key, model:model, messages:context, stream:p.stream)
        } catch { notice = safe(error); return }
        let wasNewThread = thread == nil
        let previousLibrary = library
        if wasNewThread {
            var t = ChatThread(route:.init(providerID:p.id,providerName:p.name,model:model)); t.title = String((question.isEmpty ? "Image message" : question).split(whereSeparator: { $0.isWhitespace }).joined(separator:" ").prefix(64))
            library.threads.insert(t,at:0); library.lastThread = t.id
        }
        guard let ti = library.threads.firstIndex(where: { $0.id == library.lastThread }) else { return }
        let id = library.threads[ti].id, keyForDraft = draftKey, images = draftImages
        library.threads[ti].messages.append(Entry(role:.user,text:question,images:images))
        library.threads[ti].messages.append(Entry(role:.assistant,text:"",state:.writing)); library.threads[ti].updated = Date()
        guard persist() else { library = previousLibrary; return }
        draft = ""; draftImages = []; drafts[keyForDraft] = nil; imageDrafts[keyForDraft] = nil
        if wasNewThread { drafts["new"] = nil; imageDrafts["new"] = nil }
        let token = UUID(); ticket = token; working = id
        response = Task { [weak self, client] in
            do {
                try await client.reply(base:base,key:key,model:model,context:context,stream:p.stream) { [weak self] text in await self?.accept(text,token:token) }
                guard !Task.isCancelled else { return }; self?.finish(token,.complete,nil)
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.finish(token,.failed,self.safe(error))
            }
        }
    }
    private func accept(_ text: String, token: UUID) {
        guard ticket == token, !text.isEmpty, let i = library.threads.firstIndex(where: { $0.id == working }) else { return }
        buffer += text
        if library.threads[i].messages.last?.text.isEmpty == true { flushBuffer(); return }
        guard flushTask == nil else { return }
        flushTask = Task { [weak self] in try? await Task.sleep(for:.milliseconds(60)); guard !Task.isCancelled, self?.ticket == token else { return }; self?.flushBuffer() }
    }
    private func flushBuffer() {
        flushTask?.cancel(); flushTask = nil
        guard !buffer.isEmpty, let i = library.threads.firstIndex(where: { $0.id == working }), let m = library.threads[i].messages.indices.last else { return }
        library.threads[i].messages[m].text += buffer; buffer = ""; if Date().timeIntervalSince(lastWrite) > 1 { persist() }
    }
    private func finish(_ token: UUID, _ state: EntryState, _ note: String?) {
        guard ticket == token, let i = library.threads.firstIndex(where: { $0.id == working }), let m = library.threads[i].messages.indices.last else { return }
        flushBuffer(); library.threads[i].messages[m].state = state; library.threads[i].messages[m].note = note
        library.threads[i].updated = Date(); ticket = nil; working = nil; response = nil; persist()
        if UIAccessibility.isVoiceOverRunning { UIAccessibility.post(notification:.announcement,argument: state == .complete ? "Reply complete" : (note ?? "Reply stopped")) }
    }
    func stop() { guard let ticket else { return }; response?.cancel(); finish(ticket,.stopped,"Stopped by you.") }
    private func safe(_ error: Error) -> String {
        if let e = error as? PortalError { return e.localizedDescription }; if let e = error as? KeychainVault.VaultError { return e.localizedDescription }
        if let e = error as? URLError { switch e.code { case .notConnectedToInternet: return "You’re offline. Reconnect and try again."; case .timedOut: return "The provider took too long to respond."; default: return "Could not reach the provider (\(e.code.rawValue)). Check its HTTPS address and your connection." } }
        return "The operation could not be completed. Check the provider and try again."
    }
}
struct LocalFailure: LocalizedError { let message: String; init(_ message: String) { self.message = message }; var errorDescription: String? { message } }
