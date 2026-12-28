#if DEBUG
import SwiftUI

/// Exercise the very same SwiftUI environment paths as a system setting, without changing
/// the simulator for other tests. Neither the modifier nor these flags exist in Release.
struct FolioTestTraits: ViewModifier {
    private static let flags = Set(CommandLine.arguments)
    func body(content: Content) -> some View {
        content.transformEnvironment(\.dynamicTypeSize) { size in
            if Self.flags.isSuperset(of:["-PermuseUITest","-FolioLargeType"]) { size = .accessibility3 }
        }.transformEnvironment(\.layoutDirection) { direction in
            if Self.flags.isSuperset(of:["-PermuseUITest","-FolioRTL"]) { direction = .rightToLeft }
        }
    }
}

/// Only compiled into Debug. The UI suite never requires a key or sends test prompts to a provider.
@MainActor enum TestRig {
    static func make() -> Studio {
        let file = ShelfDisk(folder:FileManager.default.temporaryDirectory.appendingPathComponent("Permuse-UI-Fixture",isDirectory:true))
        if !CommandLine.arguments.contains("-KeepLibrary") { try? FileManager.default.removeItem(at:file.folder) }
        let flags = CommandLine.arguments
        // Existing interaction tests exercise the immediate-send setting.
        UserDefaults.standard.set(flags.contains("-UndoSendFixture"), forKey: "chat.undoSend")
        UserDefaults.standard.set(ComposerShortcut.standard, forKey: "chat.shortcuts")
        if flags.contains("-MotionFixture"), !flags.contains("-KeepLibrary") {
            var provider = Provider(name: "Studio", base: "https://fixture.example/v1")
            provider.updateCatalog(["atelier/brief", "gpt-6.2-sol"])
            if flags.contains("-ImageModelsFixture") {
                provider.updateCatalog(ModelCatalog(models: ["atelier/brief", "lab/paint", "vendor/gpt-image-1"],
                                                    capabilities: ["lab/paint": ModelCapabilities(generatesImages: true)]))
            }
            provider.selected = "atelier/brief"
            if flags.contains("-ContextRingFixture") {
                provider.modelCapabilities = ["atelier/brief": ModelCapabilities(contextWindow: 3072)]
            }
            if flags.contains("-FavoritesFixture") { provider.favorites = ["gpt-6.2-sol"] }
            let route = ChatRoute(providerID: provider.id, providerName: provider.name, model: "atelier/brief")
            let threads = ["Reading notes", "Ideas for the weekend"].map { title in
                ChatThread(route: route, title: title, messages: [Entry(role: .user, text: title)])
            }
            try? file.save(Library(providers: [provider], chosen: provider.id, threads: threads))
        }
        return Studio(disk:file,vault:MemoryVault(),client:FixtureService(hold: flags.contains("-HoldReplyFixture"), offline: flags.contains("-OfflineReplyFixture"), limited: flags.contains("-LengthReplyFixture")))
    }
}
final class MemoryVault: TokenVault {
    var values: [UUID:String] = [:]
    func get(_ id:UUID) throws -> String { values[id] ?? "" }; func set(_ value:String,for id:UUID) throws { values[id] = value }; func remove(_ id:UUID) throws { values[id] = nil }
}
/// A follow-up only succeeds if the first turn's JPEG is replayed byte for
/// byte, and the second user turn is a separate text-only request.
private actor PhotoReceiptFixture {
    private var original: Data?

    func reply(for turns: [Turn]) throws -> String {
        let messages = turns.filter { $0.role != .system }
        guard let first = messages.first, first.role == .user, let jpeg = first.images.first else {
            throw PortalError.badReply
        }
        if messages.count == 1 {
            if first.images.count > 1 { return "\(first.images.count) photos received." }
            guard first.content.isEmpty, first.file == nil else { throw PortalError.badReply }
            original = jpeg
            return "One photo received."
        }
        guard messages.count == 3, let original, jpeg == original, first.images.count == 1,
              first.content.isEmpty, first.file == nil, messages[1].role == .assistant,
              messages[1].content == "One photo received.", messages[1].images.isEmpty,
              messages[2].role == .user, !messages[2].content.isEmpty,
              messages[2].images.isEmpty, messages[2].file == nil else { throw PortalError.badReply }
        return "The same photo arrived with your follow-up."
    }
}

struct FixtureService: PortalServing {
    private let photoReceipt = PhotoReceiptFixture()
    let hold: Bool
    let offline: Bool
    let limited: Bool
    init(hold: Bool = false, offline: Bool = false, limited: Bool = false) { self.hold = hold; self.offline = offline; self.limited = limited }
    func discover(base:URL,key:String) async throws -> [String] {
        if base.host == "manual.example" { throw PortalError.status(404) }; return ["atelier/brief", "atelier/longform", "gpt-6.2-sol"]
    }
    func reply(base:URL,key:String,model:String,context:[Turn],stream:Bool,effort:ReasoningEffort?,requestUsage:Bool,receive:@escaping @Sendable (String) async -> Void) async throws -> ReplyInfo {
        if offline { throw URLError(.notConnectedToInternet) }
        if CommandLine.arguments.contains("-ValidateImageFixture") {
            let images = context.flatMap(\.images)
            guard !images.isEmpty, images.allSatisfy({ $0.starts(with: [0xff, 0xd8]) && UIImage(data: $0) != nil }) else {
                throw PortalError.status(422)
            }
            let request = try Wire.chat(base: base, key: key, model: model, messages: context, stream: stream)
            guard let data = request.httpBody, let payload = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let messages = payload["messages"] as? [[String: Any]] else { throw PortalError.badReply }
            let parts = messages.flatMap { $0["content"] as? [[String: Any]] ?? [] }
            let urls = parts.compactMap { ($0["image_url"] as? [String: String])?["url"] }
            guard urls == images.map({ "data:image/jpeg;base64," + $0.base64EncodedString() }) else { throw PortalError.badReply }
            let confirmation = try await photoReceipt.reply(for: context)
            await receive(confirmation)
            return ReplyInfo(model: model)
        }
        if CommandLine.arguments.contains("-ThinkingFixture") { try await Task.sleep(for: .seconds(3)) }
        try await Task.sleep(for:.milliseconds(800)); await receive("Start with the question you want to answer. ")
        if limited { return ReplyInfo(model: model, interruption: .length) }
        if hold { try await Task.sleep(for:.seconds(3600)); return ReplyInfo() }
        try await Task.sleep(for:.seconds(2)); await receive("Then write one sentence that would change your mind."); return ReplyInfo(model:model,usage:.init(prompt_tokens:5,completion_tokens:12,total_tokens:17))
    }
}
#endif
