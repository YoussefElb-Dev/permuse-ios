import XCTest
@testable import PermuseCore

final class LibraryOrderTests: XCTestCase {
    func testGlobalOrderAndPinGrouping() {
        let route = ChatRoute(providerID: UUID(), providerName: "Local", model: "demo")
        let a = ChatThread(route: route, title: "Alpha", updated: Date(timeIntervalSince1970: 10))
        let b = ChatThread(route: route, title: "Bravo", updated: Date(timeIntervalSince1970: 20))
        let pinned = ChatThread(pinned: true, route: route, title: "Zulu", updated: Date(timeIntervalSince1970: 1))
        let rows = [b, pinned, a]
        XCTAssertEqual(rows.sorted(by: LibraryOrder.title.precedes).map(\.id), [pinned.id, a.id, b.id])
        XCTAssertEqual(rows.sorted(by: LibraryOrder.oldest.precedes).map(\.id), [pinned.id, a.id, b.id])
        XCTAssertEqual(rows.sorted(by: LibraryOrder.recent.precedes).map(\.id), [pinned.id, b.id, a.id])
    }
}
