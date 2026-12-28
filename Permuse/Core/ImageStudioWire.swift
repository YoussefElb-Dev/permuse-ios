import Foundation

enum ImageStudioAspect: String, CaseIterable, Codable, Sendable {
    case automatic = "Provider default", square = "Square", landscape = "Landscape", portrait = "Portrait"

    func size(for model: String) -> String? {
        let legacy = model.split(separator: "/").last?.lowercased() == "dall-e-3"
        switch self {
        case .automatic: return nil
        case .square: return "1024x1024"
        case .landscape: return legacy ? "1792x1024" : "1536x1024"
        case .portrait: return legacy ? "1024x1792" : "1024x1536"
        }
    }
}

enum ImageStudioQuality: String, CaseIterable, Codable, Sendable {
    case automatic, low, medium, high, standard, hd
}

/// Style instructions travel in the prompt so compatible providers need no
/// extra request fields. Keep the original text editable in the gallery.
enum ImageStudioStyle: String, CaseIterable, Codable, Sendable {
    case cinematic = "Cinematic", realistic = "Realistic", anime = "Anime"
    case watercolor = "Watercolor", illustration = "Illustration", ink = "Ink"

    var instruction: String {
        switch self {
        case .cinematic: return "Cinematic still with dramatic lighting, rich shadows and subtle film grain."
        case .realistic: return "Realistic photography with natural lighting, lifelike textures and true-to-life colors."
        case .anime: return "Anime illustration with expressive linework, cel shading and a vivid color palette."
        case .watercolor: return "Watercolor on textured paper with translucent washes and soft, flowing edges."
        case .illustration: return "Editorial illustration with bold shapes, flat colors and a clean silhouette."
        case .ink: return "Black ink on white paper with fine crosshatching and bold areas of contrast."
        }
    }
}

struct ImageStudioRecipe: Codable, Equatable, Sendable {
    let model: String
    let prompt: String
    var aspect: ImageStudioAspect = .automatic
    var quality: ImageStudioQuality = .automatic
    var style: ImageStudioStyle? = nil

    var renderedPrompt: String {
        guard let style else { return prompt }
        return prompt + "\n\n" + style.instruction
    }

    static func validModel(_ model: String) -> Bool {
        !model.isEmpty && model.utf8.count <= 512 &&
        !model.contains(where: \.isWhitespace) && !model.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }

    func validate() throws {
        guard Self.validModel(model),
              !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              renderedPrompt.utf8.count <= ImageStudioWire.maxPromptBytes else { throw ImageStudioError.badRecipe }
    }
}

enum ImageStudioError: Error, LocalizedError, Equatable {
    case badRecipe, invalidImage, tooLarge, badResponse, unsafeURL, credentials, galleryFull, unavailable, network
    var errorDescription: String? {
        switch self {
        case .badRecipe: return "Choose an image model and enter a prompt of up to 32 KB."
        case .invalidImage: return "Choose a supported still image. It may be damaged, animated, or too large to open safely."
        case .tooLarge: return "The image or provider response exceeds the size limit. Try a smaller image."
        case .badResponse: return "The provider did not return a compatible image. Check the image model and settings."
        case .unsafeURL: return "The provider returned an unsafe download address."
        case .credentials: return "The provider key is unavailable or invalid. Check it in Providers."
        case .galleryFull: return "The gallery is full. Delete an image before creating another."
        case .unavailable: return "The local image gallery is unavailable. Unlock the device and try again."
        case .network: return "Could not reach the image service. Check your connection and provider settings."
        }
    }
}

enum ImageStudioWire {
    static let maxPromptBytes = 32_000
    static let maxImageBytes = 16 * 1024 * 1024
    static let maxJSONBytes = 24 * 1024 * 1024
    enum Result: Equatable { case bytes(Data), download(URL) }

    /// Edit inputs are orientation-corrected, metadata-free PNGs made by ImageStudioMedia.
    static func request(base: String, key: String, recipe: ImageStudioRecipe, editPNG: Data?) throws -> URLRequest {
        try recipe.validate()
        guard key.utf8.count <= 8192, key.utf8.allSatisfy({ (33...126).contains($0) }) else { throw ImageStudioError.credentials }
        let url = try Endpoint.base(base).appendingPathComponent("images").appendingPathComponent(editPNG == nil ? "generations" : "edits")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !key.isEmpty { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        var fields = [("model", recipe.model), ("prompt", recipe.renderedPrompt)]
        if let size = recipe.aspect.size(for: recipe.model) { fields.append(("size", size)) }
        if recipe.quality != .automatic { fields.append(("quality", recipe.quality.rawValue)) }
        // Leave response_format unset: GPT Image returns base64; DALL·E defaults to a URL.
        if let image = editPNG {
            guard !image.isEmpty, image.count <= maxImageBytes else { throw ImageStudioError.tooLarge }
            guard image.starts(with: [137,80,78,71,13,10,26,10]) else { throw ImageStudioError.invalidImage }
            let boundary = "permuse-" + UUID().uuidString
            var body = Data()
            for (name, value) in fields + [("n", "1")] {
                body.append(contentsOf: "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8)
            }
            body.append(contentsOf: "--\(boundary)\r\nContent-Disposition: form-data; name=\"image\"; filename=\"input.png\"\r\nContent-Type: image/png\r\n\r\n".utf8)
            body.append(image)
            body.append(contentsOf: "\r\n--\(boundary)--\r\n".utf8)
            request.setValue("multipart/form-data; boundary=" + boundary, forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        } else {
            var json: [String: Any] = ["n": 1]
            for (name, value) in fields { json[name] = value }
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: json)
        }
        return request
    }

    static func result(_ data: Data) throws -> Result {
        struct Item: Decodable { let b64_json: String?; let url: String? }
        struct Envelope: Decodable {
            enum CodingKeys: String, CodingKey { case data }
            let item: Item
            init(from decoder: Decoder) throws {
                let root = try decoder.container(keyedBy: CodingKeys.self)
                var items = try root.nestedUnkeyedContainer(forKey: .data)
                guard items.count == 1 else { throw ImageStudioError.badResponse }
                item = try items.decode(Item.self)
            }
        }
        guard data.count <= maxJSONBytes else { throw ImageStudioError.tooLarge }
        guard let item = try? JSONDecoder().decode(Envelope.self, from: data).item else { throw ImageStudioError.badResponse }
        if let encoded = item.b64_json {
            guard encoded.utf8.count <= ((maxImageBytes + 2) / 3) * 4 else { throw ImageStudioError.tooLarge }
            guard let image = Data(base64Encoded: encoded), !image.isEmpty else { throw ImageStudioError.badResponse }
            guard image.count <= maxImageBytes else { throw ImageStudioError.tooLarge }
            return .bytes(image)
        }
        guard let raw = item.url else { throw ImageStudioError.badResponse }
        guard raw.utf8.count <= 16_384, !raw.contains(where: { $0.isWhitespace || $0 == "\\" }),
              let parts = URLComponents(string: raw), parts.scheme?.lowercased() == "https",
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil, parts.fragment == nil,
              let url = parts.url else { throw ImageStudioError.unsafeURL }
        return .download(url)
    }
}
