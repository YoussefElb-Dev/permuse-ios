import Foundation

protocol PortalServing {
    func discover(base: URL, key: String) async throws -> [String]
    func reply(base: URL, key: String, model: String, context: [Turn], stream: Bool, receive: @escaping @Sendable (String) async -> Void) async throws
}

final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
struct PortalClient: PortalServing {
    var configuration: () -> URLSessionConfiguration = { .ephemeral }
    private func withBytes<T>(_ request: URLRequest, _ read: (URLSession.AsyncBytes, HTTPURLResponse) async throws -> T) async throws -> T {
        let config = configuration(); config.httpShouldSetCookies = false; config.httpCookieStorage = nil
        config.urlCredentialStorage = nil; config.urlCache = nil; config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForResource = 300
        let session = URLSession(configuration:config, delegate:NoRedirect(), delegateQueue:nil)
        defer { session.invalidateAndCancel() }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let (bytes, response) = try await session.bytes(for:request)
            guard let http = response as? HTTPURLResponse else { throw PortalError.badReply }
            guard (200..<300).contains(http.statusCode) else { throw PortalError.status(http.statusCode) }
            return try await read(bytes,http)
        } onCancel: { session.invalidateAndCancel() }
    }
    private func bounded(_ bytes: URLSession.AsyncBytes) async throws -> Data {
        var data = Data()
        for try await byte in bytes { guard data.count < 4 * 1024 * 1024 else { throw PortalError.tooLarge }; data.append(byte) }
        try Task.checkCancellation(); return data
    }
    func discover(base: URL, key: String) async throws -> [String] {
        try await withBytes(Wire.catalog(base:base,key:key)) { bytes,_ in try Wire.models(await bounded(bytes)) }
    }
    func reply(base: URL, key: String, model: String, context: [Turn], stream: Bool,
               receive: @escaping @Sendable (String) async -> Void) async throws {
        let request = try Wire.chat(base:base,key:key,model:model,messages:context,stream:stream)
        try await withBytes(request) { bytes,http in
            if http.mimeType?.lowercased().contains("json") == true || !stream {
                let result = try Wire.fullResult(await bounded(bytes)); try Task.checkCancellation()
                await receive(result.text)
                if let problem = result.problem { throw problem }
                return
            }
            var frames = EventFrames(), size = 0, produced = false, finished = false
            func emit(_ value: String) async throws -> Bool {
                try Task.checkCancellation(); switch try Wire.event(value) {
                case .end: finished = true; return true
                case .interrupted(let text, let problem):
                    if !text.isEmpty { await receive(text) }
                    throw problem
                case .piece(let text, let last):
                    if !text.isEmpty { produced = true; await receive(text) }; if last { finished = true }; return last
                }
            }
            for try await byte in bytes {
                size += 1; guard size <= 12 * 1024 * 1024 else { throw PortalError.tooLarge }
                if let value = try frames.push(byte), try await emit(value) { break }
            }
            if !finished, let value = try frames.finish() { _ = try await emit(value) }
            try Task.checkCancellation(); guard finished else { throw PortalError.unfinished }; guard produced else { throw PortalError.emptyReply }
        }
    }
}
