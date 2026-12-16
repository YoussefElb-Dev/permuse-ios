#if DEBUG
import Foundation

/// Only compiled into Debug. The UI suite never requires a key or sends test prompts to a provider.
@MainActor enum TestRig {
    static func make() -> Studio {
        let file = ShelfDisk(folder:FileManager.default.temporaryDirectory.appendingPathComponent("Permuse-UI-Fixture",isDirectory:true))
        if !CommandLine.arguments.contains("-KeepLibrary") { try? FileManager.default.removeItem(at:file.folder) }
        let replyDelay: Duration = CommandLine.arguments.contains("-HoldReply") ? .seconds(30) : .seconds(2)
        return Studio(disk:file,vault:MemoryVault(),client:FixtureService(replyDelay:replyDelay))
    }
}
final class MemoryVault: TokenVault {
    var values: [UUID:String] = [:]
    func get(_ id:UUID) throws -> String { values[id] ?? "" }
    func set(_ value:String,for id:UUID) throws { values[id] = value.isEmpty ? nil : value }
    func remove(_ id:UUID) throws { values[id] = nil }
}
struct FixtureService: PortalServing {
    var replyDelay: Duration = .seconds(2)
    func discover(base:URL,key:String) async throws -> [String] {
        if base.host == "manual.example" { throw PortalError.status(404) }; return ["atelier/brief", "atelier/longform"]
    }
    func reply(base:URL,key:String,model:String,context:[Turn],stream:Bool,receive:@escaping @Sendable (String) async -> Void) async throws {
        try await Task.sleep(for:.milliseconds(800)); await receive("Start with the question you want to answer. ")
        try await Task.sleep(for:replyDelay); await receive("Then write one sentence that would change your mind.")
    }
}
#endif
