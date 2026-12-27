import AVFoundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import Vision
import VisionKit

enum MediaCaptureOCR {
    static let maxScanPages = 24
    static let maxSelectedPages = 6
    static let maxTextBytes = 60_000

    // Validate the entire selection before asking VisionKit for even one image.
    @MainActor static func read(pageCount: Int, selected: Set<Int>,
                                readPage: @MainActor (Int, Int) async throws -> String) async throws -> String {
        guard (1...maxScanPages).contains(pageCount), (1...maxSelectedPages).contains(selected.count),
              selected.allSatisfy({ (0..<pageCount).contains($0) }) else {
            throw LocalFailure("Choose 1–\(maxSelectedPages) pages from a scan of up to \(maxScanPages) pages.")
        }
        var text = "", bytes = 0
        for index in selected.sorted() {
            try Task.checkCancellation()
            let page = try await readPage(index, maxTextBytes - bytes)
            try Task.checkCancellation()
            try append(page, to: &text, bytes: &bytes, separator: "\n\n", limit: maxTextBytes)
        }
        guard !text.isEmpty else { throw LocalFailure("No readable text was found on the chosen pages. Try a clearer scan or choose other pages.") }
        return text
    }

    private static func append(_ part: String, to text: inout String, bytes: inout Int,
                               separator: String, limit: Int) throws {
        let value = part.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        let join = text.isEmpty ? "" : separator
        let added = join.utf8.count + value.utf8.count
        guard added <= limit - bytes else { throw LocalFailure("The chosen text exceeds 60 KB. Read fewer pages at a time.") }
        text += join + value
        bytes += added
    }

    // These non-actor async functions do the rendering and Vision work off the UI actor.
    static func recognize(_ image: UIImage, limit: Int) async throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try autoreleasepool {
                guard let pixels = try scaled(image, longestEdge: 2200).cgImage else {
                    throw LocalFailure("This page could not be opened.")
                }
                try Task.checkCancellation()
                try VNImageRequestHandler(cgImage: pixels, options: [:]).perform([request])
                try Task.checkCancellation()
                var text = "", bytes = 0
                for observation in request.results ?? [] {
                    if let line = observation.topCandidates(1).first?.string {
                        try append(line, to: &text, bytes: &bytes, separator: "\n", limit: limit)
                    }
                }
                return text
            }
        } onCancel: { request.cancel() }
    }

    static func preparePhoto(_ image: UIImage) async throws -> Data {
        try Task.checkCancellation()
        return try autoreleasepool {
            guard let data = try scaled(image, longestEdge: 1600).pngData() else {
                throw LocalFailure("This photo could not be opened.")
            }
            try Task.checkCancellation()
            return try ImagePrompt.prepare(data)
        }
    }

    private static func scaled(_ image: UIImage, longestEdge: CGFloat) throws -> UIImage {
        let size = image.size
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else {
            throw LocalFailure("The camera returned an empty image.")
        }
        let scale = min(image.scale, longestEdge / max(size.width, size.height))
        let target = CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: target, format: format).image { context in
            let rect = CGRect(origin: .zero, size: target)
            context.cgContext.setFillColor(UIColor.white.cgColor)
            context.cgContext.fill(rect)
            image.draw(in: rect) // Apply the camera orientation before dropping metadata.
        }
    }
}

enum MediaCaptureKind { case photo, scan }
struct MediaCaptureSheet: Identifiable {
    let id = UUID()
    let kind: MediaCaptureKind
}

@MainActor final class MediaCaptureImages: ObservableObject {
    @Published var sheet: MediaCaptureSheet?
    @Published private(set) var progress: String?
    @Published private(set) var photo: Data?
    @Published private(set) var scan: VNDocumentCameraScan?
    @Published var selected = Set<Int>()
    @Published var text = ""
    @Published private(set) var readPages: [Int] = []
    @Published var message: String?

    private var work: Task<Void, Never>?
    private var authorizedSheet: MediaCaptureSheet?

    func open(_ kind: MediaCaptureKind) {
        reset()
        guard available(kind) else { return }
        progress = "Waiting for camera access…"
        work = Task {
            guard !Task.isCancelled else { return }
            let granted: Bool
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: granted = true
            case .notDetermined: granted = await AVCaptureDevice.requestAccess(for: .video)
            default: granted = false
            }
            guard !Task.isCancelled else { return }
            work = nil
            guard granted else {
                progress = nil
                message = "Camera access is off or restricted. Check Settings → Privacy & Security → Camera."
                return
            }
            authorizedSheet = MediaCaptureSheet(kind: kind)
            presentWhenActive()
        }
    }

    // A permission prompt can finish before the scene becomes active again.
    func presentWhenActive() {
        guard let next = authorizedSheet, UIApplication.shared.applicationState == .active else { return }
        authorizedSheet = nil
        progress = nil
        if available(next.kind) { sheet = next }
    }

    private func available(_ kind: MediaCaptureKind) -> Bool {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            message = "No camera is available on this device."
            return false
        }
        switch kind {
        case .photo:
            guard UIImagePickerController.availableMediaTypes(for: .camera)?.contains(UTType.image.identifier) == true else {
                message = "This camera cannot take still photos."
                return false
            }
        case .scan:
            guard VNDocumentCameraViewController.isSupported else {
                message = "Document scanning is unavailable on this device."
                return false
            }
        }
        return true
    }

    func receive(_ outcome: MediaCaptureOutcome, from presented: MediaCaptureSheet) {
        guard sheet?.id == presented.id else { return } // A canceled or stale delegate callback.
        sheet = nil
        switch outcome {
        case .cancelled: break
        case .failed(let reason): message = reason
        case .photo(let image):
            progress = "Preparing your photo…"
            work = Task {
                do {
                    let jpeg = try await MediaCaptureOCR.preparePhoto(image)
                    try Task.checkCancellation()
                    photo = jpeg
                } catch { if !Task.isCancelled { message = error.localizedDescription } }
                if !Task.isCancelled { progress = nil; work = nil }
            }
        case .scan(let document):
            guard (1...MediaCaptureOCR.maxScanPages).contains(document.pageCount) else {
                message = "Scan between 1 and \(MediaCaptureOCR.maxScanPages) pages at a time."
                return
            }
            selected = []
            scan = document
        }
    }

    func readSelection() {
        guard let scan, work == nil, !selected.isEmpty else { return }
        let pages = selected
        progress = "Reading chosen pages…"
        message = nil
        work = Task {
            do {
                let result = try await MediaCaptureOCR.read(pageCount: scan.pageCount, selected: pages) { index, budget in
                    self.progress = "Reading page \(index + 1)…"
                    // Materialize only this chosen page; never build an array of page images.
                    return try await MediaCaptureOCR.recognize(scan.imageOfPage(at: index), limit: budget)
                }
                try Task.checkCancellation()
                text = result
                readPages = pages.sorted().map { $0 + 1 }
                self.scan = nil
                selected = []
            } catch { if !Task.isCancelled { message = error.localizedDescription } }
            if !Task.isCancelled { progress = nil; work = nil }
        }
    }

    func reset() {
        work?.cancel(); work = nil
        authorizedSheet = nil; sheet = nil; progress = nil
        photo = nil; scan = nil; selected = []; text = ""; readPages = []; message = nil
    }
}

enum MediaCaptureOutcome {
    case cancelled, failed(String), photo(UIImage), scan(VNDocumentCameraScan)
}

@MainActor struct MediaCaptureController: UIViewControllerRepresentable {
    let kind: MediaCaptureKind
    let finish: (MediaCaptureOutcome) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }
    func makeUIViewController(context: Context) -> UIViewController {
        switch kind {
        case .photo:
            let camera = UIImagePickerController()
            camera.sourceType = .camera
            camera.mediaTypes = [UTType.image.identifier]
            camera.cameraCaptureMode = .photo
            camera.delegate = context.coordinator
            return camera
        case .scan:
            let scanner = VNDocumentCameraViewController()
            scanner.delegate = context.coordinator
            return scanner
        }
    }
    func updateUIViewController(_ controller: UIViewController, context: Context) {}
    static func dismantleUIViewController(_ controller: UIViewController, coordinator: Coordinator) {
        (controller as? UIImagePickerController)?.delegate = nil
        (controller as? VNDocumentCameraViewController)?.delegate = nil
    }

    @MainActor final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate, @preconcurrency VNDocumentCameraViewControllerDelegate {
        let finish: (MediaCaptureOutcome) -> Void
        init(finish: @escaping (MediaCaptureOutcome) -> Void) { self.finish = finish }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { finish(.cancelled) }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            guard let image = info[.originalImage] as? UIImage else { finish(.failed("The camera returned no photo.")); return }
            finish(.photo(image))
        }
        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { finish(.cancelled) }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) { finish(.failed(error.localizedDescription)) }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) { finish(.scan(scan)) }
    }
}
