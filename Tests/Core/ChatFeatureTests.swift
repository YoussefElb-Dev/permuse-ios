import XCTest
@testable import PermuseCore

final class ChatFeatureTests: XCTestCase {
    func testBranchCopiesPrefixAndPreservesOriginalModelAndCode() throws {
        let originalRoute = ChatRoute(providerID:UUID(),providerName:"A",model:"alpha")
        let entries = [Entry(role:.user,text:"Hello"),Entry(role:.assistant,text:"~~~swift\nprint(1)\n~~~"),Entry(role:.user,text:"Later")]
        let original = ChatThread(route:originalRoute,messages:entries)
        let fork = try XCTUnwrap(original.branch(through:entries[1].id,to:.init(providerID:UUID(),providerName:"B",model:"beta")))
        XCTAssertEqual(fork.parent,original.id); XCTAssertNotEqual(fork.id,original.id); XCTAssertEqual(fork.messages.count,2)
        XCTAssertEqual(fork.messages.last?.model,"alpha"); XCTAssertTrue(fork.markdown.contains(entries[1].text)); XCTAssertFalse(fork.markdown.contains("Later")); XCTAssertEqual(original.messages.count,3)
    }
    func testPrePresetLibraryStillDecodes() throws {
        let lib = try JSONDecoder().decode(Library.self,from:Data(#"{"version":1,"providers":[],"threads":[]}"#.utf8))
        XCTAssertNil(lib.presets)
    }
    func testImageAndInstructionsAreEncodedForTheChosenRoute() throws {
        let r = try Wire.chat(base:Endpoint.base("https://example.test/v1"),key:"",model:"vision",messages:[.init(role:.system,content:"Brief"),.init(role:.user,content:"Explain",image:Data([1,2,3]))],stream:true,requestUsage:true)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with:XCTUnwrap(r.httpBody)) as? [String:Any]); let messages = try XCTUnwrap(json["messages"] as? [[String:Any]])
        XCTAssertEqual(messages.first?["role"] as? String,"system"); let parts = try XCTUnwrap(messages.last?["content"] as? [[String:Any]])
        XCTAssertEqual((parts.last?["image_url"] as? [String:String])?["url"],"data:image/jpeg;base64,AQID"); XCTAssertEqual(json["stream_options"] as? [String:Bool],["include_usage":true])
    }
}
