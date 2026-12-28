import XCTest
@testable import PermuseCore

final class FolioPresentationTests: XCTestCase {
    func testComposingSoftensTheEmblemWithoutRestartingItsClock() {
        let rate = Double(EmblemPose.framesPerSecond)
        for frame in 0..<Int(rate * EmblemPose.loopDuration) {
            let time = Double(frame) / rate
            let normal = EmblemPose(seconds: time, engaged: false)
            let editing = EmblemPose(seconds: time, engaged: false, subdued: true)
            XCTAssertEqual(editing.rotation, normal.rotation)
            XCTAssertEqual(editing.orbit, normal.orbit)
            XCTAssertEqual(editing.lift, normal.lift * 0.4, accuracy: 1e-6)
            XCTAssertEqual(editing.scale - 1, (normal.scale - 1) * 0.4, accuracy: 1e-6)
            XCTAssertEqual(editing.tilt, normal.tilt * 0.4, accuracy: 1e-6)
        }
    }

    func testEmblemRimAndMarkLoopAtTheSameFrame() {
        XCTAssertEqual(EmblemPose.framesPerSecond, 60)
        let rate = Double(EmblemPose.framesPerSecond)
        let frameCount = Int((EmblemPose.loopDuration * rate).rounded())
        XCTAssertEqual(frameCount, 648)
        for engaged in [false, true] {
            // Use sine and cosine because an angle can wrap through 2π.
            let start = EmblemPose(seconds: 0, engaged: engaged)
            let end = EmblemPose(seconds: Double(frameCount) / rate, engaged: engaged)
            XCTAssertEqual(start.rotation, end.rotation, accuracy: 1e-8)
            XCTAssertEqual(start.tilt, end.tilt, accuracy: 1e-8)
            XCTAssertEqual(sin(start.orbit), sin(end.orbit), accuracy: 1e-8)
            XCTAssertEqual(cos(start.orbit), cos(end.orbit), accuracy: 1e-8)
            for frame in 0..<frameCount {
                let a = EmblemPose(seconds: Double(frame) / rate, engaged: engaged)
                let b = EmblemPose(seconds: Double(frame + 1) / rate, engaged: engaged)
                let delta = atan2(sin(b.orbit - a.orbit), cos(b.orbit - a.orbit))
                XCTAssertGreaterThan(delta, 0)
                XCTAssertLessThan(delta, 0.06)
            }
        }
    }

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
