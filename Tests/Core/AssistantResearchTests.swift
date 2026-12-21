import XCTest
@testable import PermuseCore

final class AssistantResearchTests: XCTestCase {
    func testOnlyExplicitCommandsOpenToolsAndPromptsPreserveCase() {
        XCTAssertEqual(AssistantCommand.parse(" /IMAGE  A Blue Cat\nby the sea "),.init(destination:.images,input:"A Blue Cat\nby the sea"))
        XCTAssertNil(AssistantCommand.parse("/help", hasAttachments: true))
        XCTAssertEqual(AssistantCommand.parse("/help", hasAttachments: false), .init(destination: .capabilities, input: ""))
        XCTAssertNil(AssistantCommand.parse("Discuss /image")); XCTAssertNil(AssistantCommand.parse("/images")); XCTAssertNil(AssistantCommand.parse("/voice ordinary text"))
    }
    func testWebSearchUsesOnlyExplicitInputAndRequestsSources() throws {
        let r = try ResearchWire.request(base: XCTUnwrap(URL(string:"https://example.org/v1")),key:"test",model:"test-model",question:" A question ")
        XCTAssertEqual(r.url?.path,"/v1/responses");XCTAssertEqual(r.value(forHTTPHeaderField:"Authorization"),"Bearer test")
        let body=try XCTUnwrap(JSONSerialization.jsonObject(with:XCTUnwrap(r.httpBody)) as? [String:Any]);XCTAssertEqual(body["input"] as? String,"A question");XCTAssertEqual(body["store"] as? Bool,false);XCTAssertNil(body["messages"])
        XCTAssertEqual((body["tools"] as? [[String:String]])?.first?["type"],"web_search")
    }
    func testWebSearchRequiresAnActualSearchAndSafeCitations() throws {
        let call:[String:Any]=["type":"web_search_call","status":"completed"]
        func message(_ urls:[String]) -> [String:Any] { ["type":"message","content":[["type":"output_text","text":"Answer","annotations":urls.map{["type":"url_citation","url":$0,"title":"Source"]}]]] }
        func response(_ items:[[String:Any]]) throws -> Data {try JSONSerialization.data(withJSONObject:["status":"completed","output":items])}
        let good="https://example.org/source",bad="https://user:pass@example.org/secret"
        let answer=try ResearchWire.answer(response([call,message([good,bad,good,"file:///tmp/read"])]))
        XCTAssertEqual(answer.sources.map(\.url.absoluteString),[good]);XCTAssertTrue(answer.draft.contains(good))
        XCTAssertThrowsError(try ResearchWire.answer(response([message([good])])));XCTAssertThrowsError(try ResearchWire.answer(response([call,message([bad])])))
    }
    func testCanvasOnlyReplacesChosenDuplicateAndRejectsStaleEdit() {
        let doc="Same\n\nMiddle\n\nSame"
        XCTAssertEqual(CanvasRevision.replace(in:doc,snapshot:doc,at:2,with:"New"),"Same\n\nMiddle\n\nNew")
        XCTAssertNil(CanvasRevision.replace(in:doc+"!",snapshot:doc,at:2,with:"New"));XCTAssertNil(CanvasRevision.replace(in:doc,snapshot:doc,at:4,with:"New"))
    }
}
