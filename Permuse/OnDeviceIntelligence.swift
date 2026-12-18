import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Each request gets a fresh session. No chat history, tools, credentials or network fallback.
enum OnDeviceIntelligence {
    static var unavailableReason: String? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return nil
            case .unavailable(.deviceNotEligible): return "This iPhone doesn’t support Apple Intelligence."
            case .unavailable(.appleIntelligenceNotEnabled): return "Turn on Apple Intelligence in Settings → Apple Intelligence & Siri."
            case .unavailable(.modelNotReady): return "The on-device model isn’t ready. Connect to Wi-Fi for setup, then check again."
            default: return "The on-device model is unavailable. Check your language, region and Apple Intelligence settings."
            }
        }
        #endif
        return "On-device AI requires iOS 26 or later and a compatible iPhone with Apple Intelligence."
    }

    static func generate(instructions: String, input: String) async throws -> String {
        try Task.checkCancellation()
        if let reason = unavailableReason { throw LocalFailure(reason) }
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            let session = LanguageModelSession(instructions: instructions)
            do {
                let response = try await session.respond(to: input)
                try Task.checkCancellation()
                return response.content
            } catch {
                try Task.checkCancellation()
                throw LocalFailure(unavailableReason ?? "The on-device model couldn’t finish. Try shorter text, rephrase the request or choose another language.")
            }
        }
        #endif
        throw LocalFailure("On-device AI isn’t available here.")
    }
}
