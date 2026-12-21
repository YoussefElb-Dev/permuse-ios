import Foundation
import XCTest
@testable import PermuseCore
final class EndpointTests: XCTestCase {
    func testNormalizesVersionedBaseWithoutDuplicatingVersion() throws {
        XCTAssertEqual(try Endpoint.base("  https://example.org/proxy/v1/  ").absoluteString, "https://example.org/proxy/v1")
    }
}
