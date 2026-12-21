import Foundation

struct ModelCapabilities: Codable, Equatable, Sendable {
    var supportsImages: Bool? = nil
    var contextWindow: Int? = nil
}

struct ModelCatalog: Equatable, Sendable {
    let models: [String]
    var capabilities: [String: ModelCapabilities] = [:]
}

extension Wire {
    /// OpenAI-compatible catalogs may include OpenRouter's explicit capability fields.
    /// Missing or malformed optional metadata leaves the corresponding capability unknown.
    static func modelCatalog(_ data: Data) throws -> ModelCatalog {
        guard let catalog = try? JSONDecoder().decode(CatalogResponse.self, from: data) else {
            throw PortalError.badCatalog
        }
        var models = Set<String>()
        var capabilities: [String: ModelCapabilities] = [:]
        for entry in catalog.data {
            let model = entry.id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !model.isEmpty else { continue }
            models.insert(model)
            var metadata = capabilities[model] ?? ModelCapabilities()
            metadata.supportsImages = entry.capabilities.supportsImages ?? metadata.supportsImages
            metadata.contextWindow = entry.capabilities.contextWindow ?? metadata.contextWindow
            if metadata != ModelCapabilities() { capabilities[model] = metadata }
        }
        guard !models.isEmpty else { throw PortalError.badCatalog }
        return ModelCatalog(models: models.sorted(), capabilities: capabilities)
    }
}

private struct CatalogResponse: Decodable {
    let data: [CatalogEntry]
}

private struct CatalogEntry: Decodable {
    private struct Architecture: Decodable {
        let input_modalities: [String]?
    }

    let id: String
    let capabilities: ModelCapabilities

    private enum CodingKeys: String, CodingKey { case id, architecture, input_modalities, context_length }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        let architecture = try? values.decode(Architecture.self, forKey: .architecture)
        let context = try? values.decode(Int.self, forKey: .context_length)
        var metadata = ModelCapabilities()
        let direct = try? values.decode([String].self, forKey: .input_modalities)
        for list in [architecture?.input_modalities, direct] {
            guard let list, !list.isEmpty else { continue }
            let modalities = list.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            guard !modalities.contains("") else { continue }
            metadata.supportsImages = modalities.contains("image")
            break
        }
        if let context, context > 0 { metadata.contextWindow = context }
        capabilities = metadata
    }
}
