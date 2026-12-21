import CoreLocation
import XCTest
@testable import Permuse

final class LocationContextTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    private func fix(_ latitude: Double = 37.774926, _ longitude: Double = -122.419416,
                     age: TimeInterval = 0, accuracy: Double = 6.1) -> CLLocation {
        CLLocation(coordinate: .init(latitude: latitude, longitude: longitude), altitude: 0,
                   horizontalAccuracy: accuracy, verticalAccuracy: -1, timestamp: now.addingTimeInterval(-age))
    }

    func testApproximateReviewContainsOnlyRoundedCoordinatesEvenWithFullAccess() {
        for authorization: CLAccuracyAuthorization in [.fullAccuracy, .reducedAccuracy] {
            let review = LocationContextPrecision.approximate.review([fix(age: 2)], authorization: authorization, now: now)
            XCTAssertEqual(review, """
            Approximate location (rounded to 0.01°): 37.77, -122.42
            Measured: 2023-11-14T22:13:18Z
            Device accuracy before rounding: ±7 m
            """)
        }
    }

    func testExactRequiresFullAccuracyAndKeepsFiveDecimalPlaces() throws {
        let precision = LocationContextPrecision.exact
        XCTAssertNil(precision.review([fix()], authorization: .reducedAccuracy, now: now))
        let review = try XCTUnwrap(precision.review([fix()], authorization: .fullAccuracy, now: now))
        XCTAssertEqual(review.components(separatedBy: "\n").first, "Precise location: 37.77493, -122.41942")
    }

    func testRoundingHandlesNegativeMidpointsAndDoesNotDiscloseNegativeZero() throws {
        func firstLine(_ fix: CLLocation) throws -> String {
            let review = try XCTUnwrap(LocationContextPrecision.approximate.review([fix], authorization: .fullAccuracy, now: now))
            return try XCTUnwrap(review.components(separatedBy: "\n").first)
        }
        XCTAssertTrue(try firstLine(fix(12.125, -4.125)).hasSuffix(": 12.13, -4.13"))
        XCTAssertTrue(try firstLine(fix(-0.0001, 179.9999)).hasSuffix(": 0.00, 180.00"))
    }

    func testStaleFutureAndInvalidFixesCannotProduceReviewText() {
        let precision = LocationContextPrecision.approximate
        XCTAssertNil(precision.review([], authorization: .fullAccuracy, now: now))
        for badFix in [fix(age: 121), fix(age: -1), fix(accuracy: -1), fix(accuracy: .infinity)] {
            XCTAssertNil(precision.review([badFix], authorization: .fullAccuracy, now: now))
        }
        XCTAssertNotNil(precision.review([fix(age: 120)], authorization: .fullAccuracy, now: now))
    }

    func testChoosesNewestUsableMeasurementRegardlessOfCallbackOrder() throws {
        let batch = [fix(1, 2, age: 5), fix(3, 4, age: 1, accuracy: -1), fix(5, 6, age: 40)]
        let review = try XCTUnwrap(LocationContextPrecision.approximate.review(batch, authorization: .fullAccuracy, now: now))
        XCTAssertTrue(review.contains(": 1.00, 2.00\n"))
        XCTAssertTrue(review.contains("2023-11-14T22:13:15Z"))
    }
}
