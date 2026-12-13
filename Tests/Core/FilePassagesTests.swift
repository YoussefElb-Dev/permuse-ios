import Foundation
import XCTest
@testable import PermuseCore

final class FilePassagesTests: XCTestCase {
    func testFindAcrossFilesKeepsSourceAndPageWithLimitedExcerpts() {
        let a=SourceFile(name:"Calendar.pdf",pages:["unrelated",String(repeating:"A",count:400)+"Réunion"+String(repeating:"B",count:900)],kind:"PDF",detail:"")
        let b=SourceFile(name:"Minutes.txt",pages:["Reunion at the library"],kind:"Text",detail:"")
        let hits=FilePassages.search([a,b],query:" reunion ")
        XCTAssertEqual(hits.map(\.filename),[a.name,b.name]);XCTAssertEqual(hits.map(\.citation),["[\(a.tag) p.2]","[\(b.tag) p.1]"])
        XCTAssertTrue(hits[0].text.contains("Réunion"));XCTAssertLessThan(hits[0].text.count,700)
        XCTAssertEqual(FilePassages.search([a,b],query:"REUNION",limit:1).count,1);XCTAssertTrue(FilePassages.search([a,b],query:" ").isEmpty)
    }
    func testDriveGrantsAreOptionalWhenReadingOlderLibraries() throws {
        let data=Data(#"{"version":1,"providers":[],"threads":[]}"#.utf8)
        let old=try JSONDecoder().decode(Library.self,from:data);XCTAssertNil(old.driveGrants)
    }
}
