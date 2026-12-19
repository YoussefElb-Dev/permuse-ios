import Foundation
import XCTest
@testable import PermuseCore

final class AssistantPluginLocalTests: XCTestCase {
    func testOfflineCommandsReturnEditableTextOrFailLocally() throws {
        func run(_ text: String) throws -> String {
            try XCTUnwrap(OfflineCommand.parse(text)).run()
        }
        XCTAssertEqual(try run("/calc 12 * 4"), "48")
        XCTAssertEqual(try run("/convert 32 F to C"), "0 °C")
        XCTAssertEqual(try run("/checklist Wash\nDry"), "- [ ] Wash\n- [ ] Dry")
        XCTAssertEqual(try run("/dedupe blue\nblue\nGreen"), "blue\nGreen")
        XCTAssertTrue(try run("/count one two").contains("2 words"))
        XCTAssertThrowsError(try run("/calc 1 / 0"))
        XCTAssertThrowsError(try run("/convert 5 m to kg"))
        XCTAssertThrowsError(try run("/calc nan + 1"))
        XCTAssertNil(OfflineCommand.parse("Please explain /calc"))
        XCTAssertNil(OfflineCommand.parse("/calculator 1 + 1"))
        XCTAssertEqual(OfflineCommand.parse("/LOCAL My Question")?.input, "My Question")
    }

    func testMathUsesFiniteInputsAndReportsDivideByZeroAndOverflow() throws {
        XCTAssertEqual(try AssistantPluginLocal.number(" -2,5 ", locale: Locale(identifier: "fr_FR")), -2.5)
        XCTAssertEqual(try AssistantPluginMath.multiply.apply(-2.5, 4), -10)
        XCTAssertThrowsError(try AssistantPluginLocal.number("nan"))
        XCTAssertThrowsError(try AssistantPluginMath.divide.apply(1, 0))
        XCTAssertThrowsError(try AssistantPluginMath.multiply.apply(.greatestFiniteMagnitude, 2))
    }

    func testLengthMassAndTemperatureConversions() throws {
        XCTAssertEqual(try AssistantPluginUnit.miles.convert(1, to: .km), 1.609344, accuracy: 1e-8)
        XCTAssertEqual(try AssistantPluginUnit.pounds.convert(10, to: .kilograms), 4.5359237, accuracy: 1e-8)
        XCTAssertEqual(try AssistantPluginUnit.fahrenheit.convert(32, to: .celsius), 0, accuracy: 1e-8)
        XCTAssertEqual(try AssistantPluginUnit.celsius.convert(-40, to: .fahrenheit), -40, accuracy: 1e-8)
        XCTAssertThrowsError(try AssistantPluginUnit.km.convert(2, to: .pounds))
    }

    func testDateOffsetCountsLocalCalendarDaysAcrossDST() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let day = try XCTUnwrap(calendar.date(from: DateComponents(year: 2025, month: 3, day: 9, hour: 12)))
        let next = try AssistantPluginLocal.offset(day, days: "1", calendar: calendar)
        XCTAssertEqual(next.timeIntervalSince(calendar.startOfDay(for: day)), 23 * 3600)
        XCTAssertEqual(try AssistantPluginLocal.offset(next, days: "-1", calendar: calendar), calendar.startOfDay(for: day))
        XCTAssertThrowsError(try AssistantPluginLocal.offset(day, days: "1.5", calendar: calendar))
    }
}
