import Foundation
import UIKit

/// An opt-in end-to-end check. The expected digits occur only in the JPEG,
/// never in the prompt. A successful HTTP response alone proves nothing.
enum VisionProbe {
    static let prompt = "Read the four digits in this image. Reply with just those four digits."

    @MainActor static func sample() throws -> (turn: Turn, answer: String) {
        let digits = String(Int.random(in: 1000...9999))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = CGSize(width: 480, height: 200)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            (digits as NSString).draw(at: CGPoint(x: 70, y: 18), withAttributes: [
                .font: UIFont.monospacedDigitSystemFont(ofSize: 132, weight: .bold), .foregroundColor: UIColor.black
            ])
        }
        guard let jpeg = image.jpegData(compressionQuality: 0.9) else {
            throw LocalFailure("Could not create the vision test image.")
        }
        return (Turn(role: .user, content: prompt, image: jpeg), digits)
    }
}

private actor VisionAnswer {
    private var text = ""
    func append(_ fragment: String) {
        if text.utf8.count < 64 { text += String(fragment.prefix(64)) }
    }
    func matches(_ digits: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines) == digits
    }
}

@MainActor extension Studio {
    func checkVision(provider id: UUID, model: String) async throws -> Bool {
        guard !locked, !ephemeral, let p = provider(id), p.selected == model else {
            throw ProviderSetupDiagnostic.Failure.selectionChanged
        }
        try RequestPolicy.checkNetwork()
        try Task.checkCancellation()
        let sample = try VisionProbe.sample()
        try checkChatLimit(p, model: model, turns: [sample.turn])
        let key: String
        do { key = try vault.get(id) } catch { throw ProviderSetupDiagnostic.Failure.unavailableCredential }
        let answer = VisionAnswer()
        let info = try await client.reply(base: Endpoint.base(p.base), key: key, model: model,
            context: [sample.turn], stream: p.stream, effort: nil, requestUsage: p.requestUsage == true) {
                await answer.append($0)
            }
        try Task.checkCancellation()
        guard !locked, provider(id)?.selected == model else { throw ProviderSetupDiagnostic.Failure.selectionChanged }
        if info.interruption != nil { throw ProviderSetupDiagnostic.Failure.interrupted }
        return await answer.matches(sample.answer)
    }
}
