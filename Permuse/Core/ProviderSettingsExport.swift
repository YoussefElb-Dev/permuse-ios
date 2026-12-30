import Foundation

/// Deliberately encodes a settings allowlist without credentials or conversation data.
struct ProviderSettingsExport: Encodable {
    struct ProviderRecord: Encodable {
        let id: UUID
        let name: String
        let baseURL: String
        let models: [String]
        let selectedModel: String?
        let favoriteModels: [String]
        let streamResponses: Bool
        let requestTokenCounts: Bool
        let acceptOriginalFiles: Bool
        let responsesForPhotos: Bool
        let modelCapabilities: [String: ModelCapabilities]

        init(_ provider: Provider) throws {
            // Revalidate saved destinations too, including older or imported library data.
            baseURL = try Endpoint.base(provider.base).absoluteString
            id = provider.id
            name = provider.name
            models = provider.models
            selectedModel = provider.selected
            favoriteModels = (provider.favorites ?? []).filter { provider.models.contains($0) }
            streamResponses = provider.stream
            requestTokenCounts = provider.requestUsage ?? false
            acceptOriginalFiles = provider.fileParts ?? false
            responsesForPhotos = provider.responsesForPhotos == true
            var capabilities: [String: ModelCapabilities] = [:]
            for model in provider.models {
                var metadata = ModelCapabilities(supportsImages: provider.supportsImages(model))
                metadata.generatesImages = provider.modelCapabilities?[model]?.generatesImages
                if let context = provider.contextWindow(model), context > 0 { metadata.contextWindow = context }
                if metadata != ModelCapabilities() { capabilities[model] = metadata }
            }
            modelCapabilities = capabilities
        }
    }

    let formatVersion = 1
    let providers: [ProviderRecord]

    init(providers: [Provider]) throws {
        self.providers = try providers.map(ProviderRecord.init)
    }
}
