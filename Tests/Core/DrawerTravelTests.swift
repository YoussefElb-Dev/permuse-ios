import XCTest
@testable import PermuseCore

final class DrawerTravelTests: XCTestCase {
    func testOpeningStartsAtTheLeadingEdgeAndDoesNotClaimVerticalScrolls() {
        XCTAssertTrue(DrawerTravel.accepts(x: 40, y: 3, start: 14, open: false))
        XCTAssertFalse(DrawerTravel.accepts(x: 40, y: 3, start: 140, open: false))
        XCTAssertFalse(DrawerTravel.accepts(x: -20, y: 68, start: 100, open: true))
        XCTAssertFalse(DrawerTravel.accepts(x: -40, y: 3, start: 14, open: false))
    }
    func testReversalAndOvershootNeverExposeAnEdgeBehindTheDrawer() {
        XCTAssertEqual(DrawerTravel.fraction(open: true, delta: -80, width: 320), 0.75)
        XCTAssertEqual(DrawerTravel.fraction(open: true, delta: 150, width: 320), 1)
        XCTAssertEqual(DrawerTravel.fraction(open: true, delta: -400, width: 320), 0)
        XCTAssertEqual(DrawerTravel.fraction(open: false, delta: 1, width: 0), 0)
    }
    func testShortPullSpringsBackAndDeliberateFlickCommits() {
        XCTAssertTrue(DrawerTravel.destination(open: true, delta: -30, predicted: -45, width: 320))
        XCTAssertFalse(DrawerTravel.destination(open: true, delta: -65, predicted: -235, width: 320))
        XCTAssertTrue(DrawerTravel.destination(open: false, delta: 185, predicted: 186, width: 320))
        XCTAssertFalse(DrawerTravel.destination(open: false, delta: 12, predicted: 280, width: 320))
    }
}
