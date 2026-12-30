import Foundation

protocol PortalServing {
    func discover(base: URL, key: String) async throws -> [String]
    func discoverCatalog(base: URL, key: String) async throws -> ModelCatalog
    func reply(base: URL, key: String, model: String, context: [Turn], stream: Bool, effort: ReasoningEffort?, requestUsage: Bool, receive: @escaping @Sendable (String) async -> Void) async throws -> ReplyInfo
    func photoResponse(base: URL, key: String, model: String, context: [Turn], effort: ReasoningEffort?,
                       receive: @escaping @Sendable (String) async -> Void) async throws -> ReplyInfo
}

extension PortalServing {
    func photoResponse(base: URL, key: String, model: String, context: [Turn], effort: ReasoningEffort?,
                       receive: @escaping @Sendable (String) async -> Void) async throws -> ReplyInfo {
        throw ProviderSetupDiagnostic.Failure.unsupportedFeature
    }

    // The opt-in probe and actual chat use the same route. A failed request is never resent.
    func chatReply(provider: Provider, base: URL, key: String, model: String, context: [Turn], effort: ReasoningEffort?,
                   receive: @escaping @Sendable (String) async -> Void) async throws -> ReplyInfo {
        if provider.responsesForPhotos == true, context.contains(where: { $0.imageCount > 0 }) {
            return try await photoResponse(base: base, key: key, model: model, context: context, effort: effort, receive: receive)
        }
        return try await reply(base: base, key: key, model: model, context: context, stream: provider.stream,
                               effort: effort, requestUsage: provider.requestUsage == true, receive: receive)
    }

    func discoverCatalog(base: URL, key: String) async throws -> ModelCatalog {
        ModelCatalog(models: try await discover(base: base, key: key))
    }
}

final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
struct PortalClient: PortalServing {
    var configuration: () -> URLSessionConfiguration = { .ephemeral }
    private func withBytes<T>(_ request: URLRequest, diagnoseReply: Bool = false, _ read: (URLSession.AsyncBytes, HTTPURLResponse) async throws -> T) async throws -> T {
        try RequestPolicy.checkNetwork()
        let config = configuration(); config.httpShouldSetCookies = false; config.httpCookieStorage = nil
        config.urlCredentialStorage = nil; config.urlCache = nil; config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForResource = 300
        let session = URLSession(configuration:config, delegate:NoRedirect(), delegateQueue:nil)
        defer { session.invalidateAndCancel() }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let (bytes, response) = try await session.bytes(for:request)
            guard let http = response as? HTTPURLResponse else { throw PortalError.badReply }
            guard (200..<300).contains(http.statusCode) else {
                let status = http.statusCode
                guard diagnoseReply, [400, 404, 422].contains(status) else { throw PortalError.status(status) }
                // Parse bounded structured evidence only. Never retain or surface a server’s message.
                var prefix = Data()
                do {
                    for try await byte in bytes {
                        guard prefix.count < 8192 else { throw PortalError.status(status) }
                        prefix.append(byte)
                    }
                } catch { try Task.checkCancellation(); throw PortalError.status(status) }
                throw ProviderSetupDiagnostic.replyFailure(status: status, body: prefix)
            }
            return try await read(bytes,http)
        } onCancel: { session.invalidateAndCancel() }
    }
    private func bounded(_ bytes: URLSession.AsyncBytes) async throws -> Data {
        var data = Data()
        for try await byte in bytes { guard data.count < 4 * 1024 * 1024 else { throw PortalError.tooLarge }; data.append(byte) }
        try Task.checkCancellation(); return data
    }
    func discover(base: URL, key: String) async throws -> [String] {
        let catalog = try await discoverCatalog(base: base, key: key)
        return catalog.models
    }
    func discoverCatalog(base: URL, key: String) async throws -> ModelCatalog {
        try await withBytes(Wire.catalog(base:base,key:key)) { bytes,_ in try Wire.modelCatalog(await bounded(bytes)) }
    }
    func search(base:URL,key:String,model:String,question:String) async throws -> ResearchAnswer {
        let request=try ResearchWire.request(base:base,key:key,model:model,question:question)
        do { return try await withBytes(request) { bytes,_ in try ResearchWire.answer(await bounded(bytes)) } }
        catch PortalError.status(let status) where [400,404,405,422].contains(status) {throw ResearchFailure.unsupported}
    }
    func photoResponse(base: URL, key: String, model: String, context: [Turn], effort: ReasoningEffort?,
                       receive: @escaping @Sendable (String) async -> Void) async throws -> ReplyInfo {
        let request = try PhotoResponses.request(base: base, key: key, model: model, turns: context, effort: effort)
        return try await withBytes(request, diagnoseReply: true) { bytes, _ in
            let (text, info) = try PhotoResponses.parse(await bounded(bytes))
            try Task.checkCancellation()
            if !text.isEmpty { await receive(text) }
            return info
        }
    }

    func reply(base: URL, key: String, model: String, context: [Turn], stream: Bool, effort: ReasoningEffort?, requestUsage: Bool,
               receive: @escaping @Sendable (String) async -> Void) async throws -> ReplyInfo {
        let request = try Wire.chat(base:base,key:key,model:model,messages:context,stream:stream,effort:effort,requestUsage:requestUsage)
        return try await withBytes(request, diagnoseReply: true) { bytes,http in
            if http.mimeType?.lowercased().contains("json") == true || !stream {
                let data = try await bounded(bytes), reply = try Wire.fullReply(data)
                var info = (try? JSONDecoder().decode(ReplyInfo.self, from: data)) ?? ReplyInfo()
                info.interruption = reply.interruption
                try Task.checkCancellation()
                if !reply.text.isEmpty { await receive(reply.text) }
                return info
            }
            var frames = EventFrames(), size = 0, produced = false, finished = false
            var info = ReplyInfo()
            func emit(_ value: String) async throws -> Bool {
                try Task.checkCancellation()
                if let meta = try? JSONDecoder().decode(ReplyInfo.self,from:Data(value.utf8)) { info.model = meta.model ?? info.model; info.usage = meta.usage ?? info.usage }
                switch try Wire.event(value) {
                case .end: finished = true; return true
                case .interrupted(let text, let reason):
                    guard !finished else { return false }
                    if !text.isEmpty { await receive(text) }
                    info.interruption = reason; finished = true; return !requestUsage
                case .piece(let text, let last):
                    guard !finished else { return false }
                    if !text.isEmpty { produced = true; await receive(text) }; if last { finished = true }; return last && !requestUsage
                }
            }
            for try await byte in bytes {
                size += 1; guard size <= 12 * 1024 * 1024 else { throw PortalError.tooLarge }
                if let value = try frames.push(byte), try await emit(value) { break }
            }
            if !finished, let value = try frames.finish() { _ = try await emit(value) }
            try Task.checkCancellation(); guard finished else { throw PortalError.unfinished }
            guard produced || info.interruption != nil else { throw PortalError.emptyReply }; return info
        }
    }
}
