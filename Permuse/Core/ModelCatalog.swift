import Foundation

struct ModelCapabilities: Codable, Equatable, Sendable {
    var supportsImages: Bool? = nil
    var generatesImages: Bool? = nil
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
            metadata.generatesImages = entry.capabilities.generatesImages ?? metadata.generatesImages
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
    let id: String
    let capabilities: ModelCapabilities

    private enum CodingKeys: String, CodingKey { case id, architecture, input_modalities, output_modalities, context_length }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        let architecture = try? values.nestedContainer(keyedBy: CodingKeys.self, forKey: .architecture)
        func includesImage(_ key: CodingKeys) -> Bool? {
            for container in [architecture, values] {
                guard let container, let list = try? container.decode([String].self, forKey: key), !list.isEmpty else { continue }
                let modalities = list.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                guard !modalities.contains("") else { continue }
                return modalities.contains("image")
            }
            return nil
        }
        let context = try? values.decode(Int.self, forKey: .context_length)
        var metadata = ModelCapabilities()
        metadata.supportsImages = includesImage(.input_modalities)
        metadata.generatesImages = includesImage(.output_modalities)
        if let context, context > 0 { metadata.contextWindow = context }
        capabilities = metadata
    }
}
