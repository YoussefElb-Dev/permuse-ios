import XCTest
@testable import PermuseCore

final class FolioPresentationTests: XCTestCase {
    func testReducedMotionKeepsTravelAndPressesStationaryAcrossTheDrag() {
        let profile = FolioMotion(reduced:true)
        XCTAssertEqual(profile.pressScale,1); XCTAssertEqual(profile.arrivalDistance,0)
        for n in 0...10 {
            let f=CGFloat(n)/10
            XCTAssertEqual(profile.drawerOffset(progress:f,width:321,leadingSign:-1),0)
            XCTAssertEqual(profile.drawerOpacity(progress:f),Double(f),accuracy:0.001)
        }
    }
    func testTravelMirrorsAndClampsAtBothEnds() {
        let profile=FolioMotion(reduced:false)
        for f:CGFloat in [-0.1,0,0.25,0.5,1,1.2] {
            let left=profile.drawerOffset(progress:f,width:300,leadingSign:1)
            let right=profile.drawerOffset(progress:f,width:300,leadingSign:-1)
            XCTAssertEqual(left,-right); XCTAssertTrue((-300...0).contains(left)); XCTAssertEqual(profile.drawerOpacity(progress:f),1)
        }
        XCTAssertEqual(profile.drawerOffset(progress:0.25,width:300,leadingSign:1),-225)
    }
}
