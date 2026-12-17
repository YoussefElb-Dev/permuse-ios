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
        if flags.contains("-MotionFixture"), !flags.contains("-KeepLibrary") {
            var provider = Provider(name: "Studio", base: "https://fixture.example/v1")
            provider.updateCatalog(["atelier/brief", "gpt-6.2-sol"])
            provider.selected = "atelier/brief"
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
struct FixtureService: PortalServing {
    let hold: Bool
    let offline: Bool
    let limited: Bool
    init(hold: Bool = false, offline: Bool = false, limited: Bool = false) { self.hold = hold; self.offline = offline; self.limited = limited }
    func discover(base:URL,key:String) async throws -> [String] {
        if base.host == "manual.example" { throw PortalError.status(404) }; return ["atelier/brief", "atelier/longform", "gpt-6.2-sol"]
    }
    func reply(base:URL,key:String,model:String,context:[Turn],stream:Bool,effort:ReasoningEffort?,requestUsage:Bool,receive:@escaping @Sendable (String) async -> Void) async throws -> ReplyInfo {
        if offline { throw URLError(.notConnectedToInternet) }
        try await Task.sleep(for:.milliseconds(800)); await receive("Start with the question you want to answer. ")
        if limited { return ReplyInfo(model: model, interruption: .length) }
        if hold { try await Task.sleep(for:.seconds(3600)); return ReplyInfo() }
        try await Task.sleep(for:.seconds(2)); await receive("Then write one sentence that would change your mind."); return ReplyInfo(model:model,usage:.init(prompt_tokens:5,completion_tokens:12,total_tokens:17))
    }
}
#endif
