import Foundation

protocol ImageStudioTransport: Sendable {
    func load(_ request: URLRequest, limit: Int) async throws -> Data
}

struct ImageStudioClient: Sendable {
    var transport: any ImageStudioTransport = ImageStudioHTTP()

    func render(base: String, key: String, recipe: ImageStudioRecipe, editPNG: Data?) async throws -> Data {
        try Task.checkCancellation()
        let request = try ImageStudioWire.request(base: base, key: key, recipe: recipe, editPNG: editPNG)
        let json = try await transport.load(request, limit: ImageStudioWire.maxJSONBytes)
        try Task.checkCancellation()
        switch try ImageStudioWire.result(json) {
        case .bytes(let image): return image
        case .download(let url):
            // Always start a new anonymous request, even when the CDN is on the provider's host.
            let address = url.absoluteString
            if !key.isEmpty, address.contains(key) || address.removingPercentEncoding?.contains(key) == true {
                throw ImageStudioError.unsafeURL
            }
            var download = URLRequest(url: url)
            download.setValue("image/*", forHTTPHeaderField: "Accept")
            let image = try await transport.load(download, limit: ImageStudioWire.maxImageBytes)
            try Task.checkCancellation()
            return image
        }
    }
}

struct ImageStudioHTTP: ImageStudioTransport {
    var configuration: @Sendable () -> URLSessionConfiguration = { .ephemeral }

    func load(_ request: URLRequest, limit: Int) async throws -> Data {
        try RequestPolicy.checkNetwork()
        let pending = PendingRequest()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                let cfg = configuration()
                cfg.httpShouldSetCookies = false; cfg.httpCookieStorage = nil
                cfg.urlCredentialStorage = nil; cfg.httpAdditionalHeaders = nil; cfg.urlCache = nil
                cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
                cfg.timeoutIntervalForRequest = 180; cfg.timeoutIntervalForResource = 300
                let delegate = ImageStudioResponse(limit: limit, continuation: continuation)
                let session = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
                pending.start(session.dataTask(with: request))
                session.finishTasksAndInvalidate()
            }
        } onCancel: { pending.cancel() }
    }

    private final class PendingRequest: @unchecked Sendable {
        private let lock = NSLock()
        private var task: URLSessionTask?
        private var cancelled = false

        func start(_ task: URLSessionTask) {
            lock.lock(); defer { lock.unlock() }
            self.task = task
            if cancelled { task.cancel() } else { task.resume() }
        }
        func cancel() {
            lock.lock(); defer { lock.unlock() }
            cancelled = true; task?.cancel()
        }
    }
}

// One request, one serial URLSession delegate queue. Count delivered chunks even if
// the length header is absent, understated, or describes compressed bytes.
private final class ImageStudioResponse: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    let limit: Int
    let continuation: CheckedContinuation<Data, Error>
    private var data = Data()
    private var failure: Error?

    init(limit: Int, continuation: CheckedContinuation<Data, Error>) {
        self.limit = limit; self.continuation = continuation
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        failure = PortalError.status(response.statusCode); completionHandler(nil)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if let http = response as? HTTPURLResponse {
            if !(200..<300).contains(http.statusCode) { failure = PortalError.status(http.statusCode) }
            else if response.expectedContentLength > Int64(limit) { failure = ImageStudioError.tooLarge }
        } else { failure = ImageStudioError.badResponse }
        completionHandler(failure == nil ? .allow : .cancel)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
        guard failure == nil else { return }
        guard chunk.count <= limit - data.count else { failure = ImageStudioError.tooLarge; dataTask.cancel(); return }
        data.append(chunk)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let failure { continuation.resume(throwing: failure) }
        else if (error as? URLError)?.code == .cancelled { continuation.resume(throwing: CancellationError()) }
        else if error != nil { continuation.resume(throwing: ImageStudioError.network) }
        else { continuation.resume(returning: data) }
    }
}
