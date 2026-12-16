import Foundation
public enum Endpoint {
    public static let nvidia = "https://integrate.api.nvidia.com/v1"

    /// Keep the path supplied by the provider. Never silently append another /v1.
    public static func base(_ raw: String) throws -> URL {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.contains(where: { $0.isWhitespace || $0 == "\\" }),
              var parts = URLComponents(string: text), parts.scheme?.lowercased() == "https",
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil else { throw PortalError.badBase }
        while parts.path.last == "/" { parts.path.removeLast() }
        let path = parts.path.lowercased()
        guard !path.hasSuffix("/models"), !path.hasSuffix("/chat/completions"),
              !path.split(separator: "/").contains(".."), !path.split(separator: "/").contains("."),
              let url = parts.url else { throw PortalError.badBase }
        return url
    }
}

public enum PortalError: LocalizedError, Equatable {
    case badBase, status(Int), badCatalog, badReply, emptyReply, unfinished, truncated, filtered, invalidImage, tooLarge, contextTooLarge, serverEvent
    public var errorDescription: String? {
        switch self {
        case .badBase: return "Enter an HTTPS base URL, including its version path if needed. Leave off /models, /chat/completions, credentials and query strings."
        case .status(401), .status(403): return "Access denied. Check the provider’s key and model permissions."
        case .status(404), .status(405): return "Endpoint not found. Check the base URL and model ID."
        case .status(429): return "The provider’s rate or quota limit was reached. Try again later."
        case .status(let code) where (300..<400).contains(code): return "Redirect blocked. Use the provider’s final HTTPS base URL."
        case .status(let code): return "The provider returned HTTP \(code). Check its configuration or service status."
        case .badCatalog: return "This provider did not return a usable model list. Enter a model ID manually."
        case .badReply: return "The response was not a compatible text chat completion."
        case .emptyReply: return "The provider finished without any displayable text. Check that this is a text chat model."
        case .unfinished: return "Connection ended before the provider finished. Any partial reply was kept."
        case .truncated: return "The provider stopped at its output limit. The partial reply was kept. Ask for a shorter answer to continue."
        case .filtered: return "The provider stopped the reply due to its content policy. Any partial text was kept."
        case .invalidImage: return "The attached images could not be sent. Use up to four JPEGs of at most 1 MB each."
        case .tooLarge: return "The provider’s response exceeded the on-device size limit."
        case .contextTooLarge: return "This conversation is too large to send. Start a new conversation to continue."
        case .serverEvent: return "The provider interrupted the response. Check the model and your account."
        }
    }
}
