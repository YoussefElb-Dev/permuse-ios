import Foundation

enum ProviderSetupOperation { case catalog, reply }

/// Only allowlisted error codes and HTTP status can affect the text shown to the user.
/// Provider messages, URLs and unknown codes may contain credentials or request data.
enum ProviderSetupDiagnostic {
    static let testPrompt = "Reply with the word OK."

    enum Failure: LocalizedError {
        case missingModel, unsupportedFeature, selectionChanged, unavailableCredential, interrupted
        var errorDescription: String? {
            switch self {
            case .missingModel: return "The provider could not find or grant access to this model. Choose another model or check its exact model ID and your key’s permissions."
            case .unsupportedFeature: return "The provider does not support a requested feature. Check the model’s chat compatibility and the provider’s streaming and token-count settings."
            case .selectionChanged: return "The provider or selected model is no longer available. Review the destination before testing again."
            case .unavailableCredential: return "The stored key could not be read. Unlock this iPhone or edit the provider’s key."
            case .interrupted: return "The provider stopped the test before completing its reply. Check the model’s output limits or content policy."
            }
        }
    }

    static func replyFailure(status: Int, body: Data) -> Error {
        struct Envelope: Decodable { struct Detail: Decodable { let code: String? }; let error: Detail }
        let code = (try? JSONDecoder().decode(Envelope.self, from: body))?.error.code
        switch (status, code) {
        case (400, "model_not_found"), (404, "model_not_found"), (422, "model_not_found"): return Failure.missingModel
        case (400, "unsupported_parameter"), (422, "unsupported_parameter"),
             (400, "unsupported_feature"), (422, "unsupported_feature"): return Failure.unsupportedFeature
        default: return PortalError.status(status)
        }
    }

    static func message(for error: Error, operation: ProviderSetupOperation, includesImages: Bool = false,
                        responsesForPhotos: Bool = false) -> String {
        if includesImages, let portal = error as? PortalError {
            switch portal {
            case .status(404), .status(405), .status(501):
                if responsesForPhotos {
                    return "Check the model and /responses endpoint. If this provider only supports Chat Completions, turn off Use Responses API for photos in Edit provider."
                }
            case .status(413):
                return "The provider’s upload limit was exceeded. Use fewer photos, or exclude earlier photos in Send preview."
            case .status(400), .status(415), .status(422):
                return "The provider rejected this request with images. Check image input in Providers, or try a single photo with a short question."
            default: break
            }
        }
        if let failure = error as? Failure { return failure.localizedDescription }
        if let transport = error as? URLError {
            switch transport.code {
            case .timedOut, .networkConnectionLost:
                return operation == .catalog ? "The catalog connection ended without a result. Check your connection or enter a model ID manually." : "No complete reply arrived. The provider may have processed and charged for this request. Check its usage before sending again."
            case .notConnectedToInternet: return operation == .reply ? "You’re offline. Reconnect and try again." : "You’re offline. Reconnect before checking the provider."
            default: return "Could not reach the provider securely. Verify its HTTPS address, your connection, and the service status."
            }
        }
        guard let portal = error as? PortalError else { return "Could not complete the check. Review the provider settings and connection." }
        switch portal {
        case .status(401): return "The provider did not accept the credential. Open Edit provider, check the stored key for this destination, and save to check again."
        case .status(403): return "The provider denied access. Check the key’s permissions and your account’s access to this endpoint."
        case .status(404), .status(405), .status(501):
            if operation == .catalog { return "No model catalog is available at this address. Check the API root, or enter the exact model ID manually; chat may still work." }
            if portal == .status(404) { return "The provider could not find the chat endpoint or model. Verify the API root and exact model ID." }
            return "This endpoint does not support the chat request. Verify that the API root supports OpenAI-compatible chat completions."
        default: return portal.localizedDescription
        }
    }
}
