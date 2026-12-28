import XCTest
@testable import PermuseCore

final class FolioPresentationTests: XCTestCase {
    func testEmblemTurnsAndLiftsWithoutChangingItsLayout() {
        let still = EmblemPose(seconds: 0, engaged: false)
        XCTAssertEqual(still.rotation, 0)
        XCTAssertEqual(still.scale, 1)
        XCTAssertEqual(still.lift, 0)
        XCTAssertEqual(EmblemPose(seconds: -1, engaged: false).rotation, 0)
        let moving = EmblemPose(seconds: 0.9, engaged: false)
        XCTAssertGreaterThan(moving.rotation, 10)
        XCTAssertGreaterThan(moving.scale, 1.05)
        XCTAssertLessThan(moving.lift, -0.015)
        XCTAssertGreaterThan(EmblemPose(seconds: 0.9, engaged: true).orbit, moving.orbit)
        for second in stride(from: 0.0, through: 10.8, by: 1.0 / 60) {
            let pose = EmblemPose(seconds: second, engaged: false)
            XCTAssertTrue((0.93...1.07).contains(pose.scale))
            XCTAssertLessThanOrEqual(abs(pose.lift), 0.02)
            let next = EmblemPose(seconds: second + 1.0 / 60, engaged: false)
            let delta = (next.rotation - pose.rotation + 360).truncatingRemainder(dividingBy: 360)
            XCTAssertTrue((0.1...1.0).contains(delta))
        }
    }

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
