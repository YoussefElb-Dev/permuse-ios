import Foundation

/// Image input alone describes vision chat, not generation. Keep catalog IDs
/// intact for the request, even when matching a provider-prefixed model name.
struct ImageModelChoices {
    let suggested: [String]
    let unconfirmed: [String]
    let presets: [String]
    var automatic: String? { suggested.first }

    init(provider: Provider, editing: Bool) {
        var declared = [String](), inferred = [String](), legacy = [String](), other = [String]()
        let models = provider.models
        for id in models where ImageStudioRecipe.validModel(id) {
            let metadata = provider.modelCapabilities?[id]
            let name = id.split(separator: "/").last?.lowercased() ?? ""
            guard metadata?.generatesImages != false else { continue }
            if editing && (metadata?.supportsImages == false || name == "dall-e-3") { continue }
            if metadata?.generatesImages == true {
                declared.append(id)
            } else if name == "dall-e-2" || name == "dall-e-3" {
                legacy.append(id)
            } else if name.hasPrefix("gpt-image-") || name.hasPrefix("chatgpt-image-")
                        || name.hasPrefix("imagen-") || name.hasPrefix("stable-diffusion-")
                        || name.hasPrefix("flux.1-") || name.hasPrefix("flux-1-")
                        || (name.hasPrefix("gemini-") && name.contains("-image")) {
                inferred.append(id)
            } else {
                other.append(id)
            }
        }
        suggested = declared + inferred + legacy
        unconfirmed = other
        // Only offer unlisted IDs as explicit choices, never as an automatic pick.
        let common = editing ? ["gpt-image-1", "gpt-image-1-mini"] : ["gpt-image-1", "gpt-image-1-mini", "dall-e-3"]
        presets = suggested.isEmpty ? common.filter { !models.contains($0) } : []
    }
}
