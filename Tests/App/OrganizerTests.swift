import Contacts
import XCTest
@testable import Permuse

final class OrganizerTests: XCTestCase {
    func testSelectingOneContactValueDoesNotIncludeTheRestOfTheContact() throws {
        let contact = CNMutableContact()
        contact.givenName = "Alex"
        contact.familyName = "Example"
        contact.organizationName = "Example Office"
        contact.phoneNumbers = [CNLabeledValue(label: nil, value: CNPhoneNumber(stringValue: "555-0100"))]
        contact.emailAddresses = [CNLabeledValue(label: nil, value: "a@example.org" as NSString),
                                  CNLabeledValue(label: nil, value: "b@example.org" as NSString)]

        let fields = OrganizerContactFields.choices(for: contact)
        XCTAssertEqual(OrganizerChoice.selectedText(in: fields, ids: []), "")
        let email = try XCTUnwrap(fields.first { $0.detail == "b@example.org" })
        XCTAssertEqual(OrganizerChoice.selectedText(in: fields, ids: [email.id]), "Email: b@example.org")
    }

    func testRecurringItemsWithTheSameTitleCanBeChosenIndividually() {
        let first = OrganizerChoice(title: "Meeting", detail: "Monday", text: "Meeting — Monday")
        let next = OrganizerChoice(title: "Meeting", detail: "Tuesday", text: "Meeting — Tuesday")
        XCTAssertEqual(OrganizerChoice.selectedText(in: [first, next], ids: [next.id]), next.text)
        XCTAssertEqual(OrganizerChoice.selectedText(in: [first, next], ids: [next.id, first.id]), first.text + "\n" + next.text)
    }

    func testEventWindowIsSevenLocalDaysAcrossSpringClockChange() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let chosen = try XCTUnwrap(calendar.date(from: DateComponents(year: 2025, month: 3, day: 8, hour: 19)))
        let window = try OrganizerStore.eventWindow(starting: chosen, calendar: calendar)
        let end = try XCTUnwrap(calendar.date(from: DateComponents(year: 2025, month: 3, day: 15, hour: 0)))
        XCTAssertEqual(window.start, calendar.startOfDay(for: chosen))
        XCTAssertEqual(window.end, end)
        XCTAssertEqual(window.duration, 167 * 3600)
    }
}
