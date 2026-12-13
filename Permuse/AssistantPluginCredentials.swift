import Foundation

/// One opt-in saved connection. Even the endpoint is stored inside the device-only Keychain item.
struct AssistantPluginCredentials {
    struct Saved: Codable { let endpoint: String; let token: String }
    private static let slot = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1))
    static let service = (Bundle.main.bundleIdentifier ?? "app.permuse.iphone") + ".assistant-plugin"
    private let vault: any TokenVault

    init(vault: any TokenVault = KeychainVault(service: AssistantPluginCredentials.service)) { self.vault = vault }

    func save(endpoint: AssistantPluginEndpoint, token: String) throws {
        try AssistantPluginWire.validateToken(token)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let data = try encoder.encode(Saved(endpoint: endpoint.url.absoluteString, token: token))
        try vault.set(String(decoding: data, as: UTF8.self), for: Self.slot)
    }

    func load() throws -> Saved? {
        let raw = try vault.get(Self.slot)
        guard !raw.isEmpty else { return nil }
        guard raw.utf8.count <= 8192, let saved = try? JSONDecoder().decode(Saved.self, from: Data(raw.utf8)) else {
            throw AssistantPluginError("The saved connection is unreadable. Forget it and enter the address again.")
        }
        _ = try AssistantPluginEndpoint(saved.endpoint)
        try AssistantPluginWire.validateToken(saved.token)
        return saved
    }

    func forget() throws { try vault.remove(Self.slot) }
}

struct AssistantPluginConnectionForm {
    private(set) var address = ""
    var token = ""

    mutating func editAddress(_ newAddress: String) {
        guard newAddress != address else { return }
        address = newAddress
        token = "" // Never carry a loaded or typed credential to a different destination.
    }

    mutating func load(_ saved: AssistantPluginCredentials.Saved) {
        address = saved.endpoint
        token = saved.token
    }
}
