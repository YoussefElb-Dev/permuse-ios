import Foundation

struct ResearchSource: Identifiable, Equatable, Sendable {
    let url: URL
    let title: String
    var id: URL { url }
}

struct ResearchAnswer: Equatable, Sendable {
    let text: String
    let sources: [ResearchSource]
    var draft: String { ([text] + sources.map { $0.title + ": " + $0.url.absoluteString }).joined(separator:"\n\n") }
}

enum ResearchFailure: LocalizedError {
    case input, unsupported, missingSearch
    var errorDescription: String? {
        switch self {
        case .input: return "Enter a question under 16 KB and choose a model."
        case .unsupported: return "This provider or model does not support web search through the Responses API. Choose a compatible model or share a webpage from Safari."
        case .missingSearch: return "The provider did not return a completed web search with cited sources. No sourced answer is available."
        }
    }
}

enum ResearchWire {
    static func request(base:URL,key:String,model:String,question:String) throws -> URLRequest {
        let input = question.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !input.isEmpty,input.utf8.count <= 16_000,!model.isEmpty else {throw ResearchFailure.input}
        var r = URLRequest(url:try Endpoint.base(base.absoluteString).appendingPathComponent("responses"))
        r.httpMethod="POST"; r.timeoutInterval=120
        r.setValue("application/json",forHTTPHeaderField:"Accept"); r.setValue("application/json",forHTTPHeaderField:"Content-Type")
        if !key.isEmpty {r.setValue("Bearer " + key,forHTTPHeaderField:"Authorization")}
        let body: [String:Any] = ["model":model,"input":input,"tools":[["type":"web_search"]],"tool_choice":"required","store":false,"instructions":"Use web search to answer the question and cite the sources used."]
        r.httpBody=try JSONSerialization.data(withJSONObject:body); return r
    }
    static func answer(_ data:Data) throws -> ResearchAnswer {
        struct Annotation:Decodable {let type:String; let url:String?; let title:String?}
        struct Part:Decodable {let type:String; let text:String?; let annotations:[Annotation]?}
        struct Output:Decodable {let type:String; let status:String?; let content:[Part]?}
        struct Response:Decodable {let status:String; let output:[Output]}
        guard data.count <= 4*1024*1024, let response=try? JSONDecoder().decode(Response.self,from:data), response.status == "completed",response.output.contains(where:{$0.type == "web_search_call" && $0.status == "completed"}) else {throw ResearchFailure.missingSearch}
        var sources=[ResearchSource](), seen=Set<URL>(), chunks=[String]()
        for item in response.output where item.type == "message" {
            for part in item.content ?? [] where part.type == "output_text" {
                if let text=part.text {chunks.append(text)}
                for a in part.annotations ?? [] where a.type == "url_citation" && sources.count < 40 {
                    guard let raw=a.url,raw.utf8.count<=8192,!raw.contains(where:{$0.isWhitespace || $0 == "\\"}),let c=URLComponents(string:raw),c.scheme?.lowercased()=="https",let host=c.host,!host.isEmpty,c.user==nil,c.password==nil,let url=c.url,seen.insert(url).inserted else {continue}
                    let title=(a.title ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
                    sources.append(.init(url:url,title:title.isEmpty ? host : String(title.prefix(220))))
                }
            }
        }
        let text=chunks.joined(separator:"\n\n").trimmingCharacters(in:.whitespacesAndNewlines)
        guard !sources.isEmpty,!text.isEmpty else {throw ResearchFailure.missingSearch}
        return ResearchAnswer(text:text,sources:sources)
    }
}

/// Use the position rather than replacing by text: repeated paragraphs are common in drafts.
enum CanvasRevision {
    static func paragraphs(_ text:String) -> [String] {text.components(separatedBy:"\n\n")}
    static func replace(in current:String,snapshot:String,at index:Int,with replacement:String) -> String? {
        var parts=paragraphs(current)
        guard current==snapshot,parts.indices.contains(index),!replacement.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {return nil}
        parts[index]=replacement
        let result=parts.joined(separator:"\n\n"); return result.utf8.count <= 100_000 ? result : nil
    }
}
