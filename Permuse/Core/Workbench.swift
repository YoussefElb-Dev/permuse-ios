import Foundation
struct Desk: Codable, Equatable, Identifiable { var id = UUID(); var name: String; var instructions: String }
struct SourceFile: Codable, Equatable, Identifiable {
    var id = UUID(); var name: String; var project: UUID?; var pages: [String]; var kind: String; var detail: String
    var tag: String { String(id.uuidString.prefix(8)) }
    func excerpt(_ index: Int) -> String { "[\(tag) p.\(index+1)] " + pages[index] }
}
struct Clip: Codable, Equatable, Identifiable { var id = UUID(); let thread: UUID; let entry: UUID; let text: String }
struct PromptForm: Codable, Equatable, Identifiable {
    var id = UUID(); var name: String; var body: String
    var fields: [String] { var seen = Set<String>(); return body.matches(of:#/\[([^\[\]\n]{1,60})\]/#).map { String($0.1) }.filter { seen.insert($0).inserted } }
    func fill(_ values: [String:String]) -> String { body.replacing(#/\[([^\[\]\n]{1,60})\]/#) { values[String($0.1)] ?? String($0.0) } }
}
struct MeterEvent: Codable, Equatable, Identifiable { var id: UUID; let date: Date; let route: ChatRoute; let tokens: TokenUsage?; var disclosure: SendDisclosure? = nil }
struct SendDisclosure: Codable, Equatable {
    let host: String, messages: Int, photos: Int, files: Int
    let instructions: Bool, location: Bool
}
struct Rate: Codable, Equatable { var input: Double; var output: Double }
struct Workbench: Codable, Equatable {
    var desks: [Desk] = []; var files: [SourceFile] = []; var clips: [Clip] = []; var forms: [PromptForm] = []
    var events: [MeterEvent] = []; var rates: [String:Rate] = [:]; var budget = 0.0
    static func key(_ r: ChatRoute) -> String { r.providerID.uuidString + ":" + r.model }
    func estimate(_ e: MeterEvent) -> Double? { guard let rate = rates[Self.key(e.route)], let a = e.tokens?.prompt_tokens, let b = e.tokens?.completion_tokens, a >= 0, b >= 0 else { return nil }; return (Double(a)*rate.input + Double(b)*rate.output)/1_000_000 }
    var month: [MeterEvent] { events.filter { Calendar.current.isDate($0.date,equalTo:Date(),toGranularity:.month) } }
}
