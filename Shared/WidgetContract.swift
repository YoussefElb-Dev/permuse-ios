import ActivityKit
import Foundation

/// These are navigation requests, never commands. No title, ID, draft or model leaves the app.
enum WidgetRoute: String, CaseIterable, Codable, Hashable {
    case favorite, recent, prompt, voice, camera, temporary, generation, images
    static let shortcuts: [Self] = [.favorite, .recent, .prompt, .voice, .camera, .temporary]
    var url: URL { URL(string: "permuse://widget/" + rawValue)! }
    init?(url: URL) {
        guard let action = Self.allCases.first(where: { $0.url.absoluteString == url.absoluteString }) else { return nil }
        self = action
    }
    var label: String {
        switch self {
        case .favorite: return "Favorites"
        case .recent: return "Recent chats"
        case .prompt: return "Quick prompts"
        case .voice: return "Voice"
        case .camera: return "Camera"
        case .temporary: return "Temporary chat"
        case .generation: return "Chat"
        case .images: return "Images"
        }
    }
    var symbol: String {
        switch self {
        case .favorite: return "star.fill"
        case .recent: return "clock.arrow.circlepath"
        case .prompt: return "text.bubble"
        case .voice: return "waveform"
        case .camera: return "camera.fill"
        case .temporary: return "bubble.left.and.exclamationmark.bubble.right"
        case .generation: return "sparkles"
        case .images: return "photo.on.rectangle"
        }
    }
}

struct PermuseActivity: ActivityAttributes {
    enum Kind: String, Codable, Hashable {
        case reply, voice, image
        var title: String {
            switch self {
            case .reply: return "Generating reply"
            case .voice: return "Voice conversation"
            case .image: return "Generating image"
            }
        }
        var route: WidgetRoute {
            switch self {
            case .reply: return .generation
            case .voice: return .voice
            case .image: return .images
            }
        }
    }
    struct ContentState: Codable, Hashable { let kind: Kind }
}
