import EventKit
import Foundation

struct OrganizerList: Identifiable, Sendable {
    let id: String
    let title: String
    let source: String
}

/// A store belongs to one navigation flow. Only display strings, never EventKit objects, go to the UI.
actor OrganizerStore {
    private lazy var store = EKEventStore()

    static func eventWindow(starting day: Date, calendar: Calendar = .current) throws -> DateInterval {
        let start = calendar.startOfDay(for: day)
        guard let end = calendar.date(byAdding: .day, value: 7, to: start) else {
            throw LocalFailure("This date range is unavailable. Choose a different start date.")
        }
        return DateInterval(start: start, end: end)
    }

    func events(starting day: Date) async throws -> [OrganizerChoice] {
        let calendar = Calendar.current
        let window = try Self.eventWindow(starting: day, calendar: calendar)
        try await authorize(.event)
        let calendars = store.calendars(for: .event)
        guard !calendars.isEmpty else { throw LocalFailure("No calendars are available. Add a calendar in Calendar, then try again.") }
        let predicate = store.predicateForEvents(withStart: window.start, end: window.end, calendars: calendars)
        let events = store.events(matching: predicate)
        try Task.checkCancellation()
        try Self.requireFullAccess(.event)
        return events.sorted { ($0.startDate ?? .distantFuture) < ($1.startDate ?? .distantFuture) }.compactMap { event in
            guard let start = event.startDate, let end = event.endDate,
                  start < window.end, end > window.start || start >= window.start else { return nil }
            let title = Self.title(event.title, fallback: "Untitled event")
            let detail: String
            if event.isAllDay {
                // EventKit's all-day end is exclusive; a one-day event must not show a second day.
                let lastDay = max(start, end.addingTimeInterval(-1))
                let from = start.formatted(date: .abbreviated, time: .omitted)
                let range = calendar.isDate(start, inSameDayAs: lastDay) ? from : from + " – " + lastDay.formatted(date: .abbreviated, time: .omitted)
                detail = range + " · All day"
            } else {
                let from = start.formatted(date: .abbreviated, time: .shortened)
                let to = end.formatted(date: calendar.isDate(start, inSameDayAs: end) ? .omitted : .abbreviated, time: .shortened)
                detail = from + " – " + to
            }
            return OrganizerChoice(title: title, detail: detail, text: "\(title) — \(detail)")
        }
    }

    func reminderLists(writableOnly: Bool) async throws -> [OrganizerList] {
        try await authorize(.reminder)
        return store.calendars(for: .reminder)
            .filter { !writableOnly || $0.allowsContentModifications }
            .map { OrganizerList(id: $0.calendarIdentifier, title: $0.title, source: $0.source?.title ?? "") }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    func reminders(in id: String) async throws -> [OrganizerChoice] {
        try Task.checkCancellation()
        try Self.requireFullAccess(.reminder)
        let list = try reminderList(id)
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: [list])
        // A canceled navigation task stops waiting immediately, even if EventKit never calls back.
        let (stream, result) = AsyncStream<[OrganizerChoice]>.makeStream()
        let request = store.fetchReminders(matching: predicate) { @Sendable reminders in
            if let reminders { result.yield(reminders.map(Self.reminderChoice)) }
            result.finish()
        }
        defer { if Task.isCancelled { store.cancelFetchRequest(request) } }
        var iterator = stream.makeAsyncIterator()
        let rows = await iterator.next()
        try Task.checkCancellation()
        try Self.requireFullAccess(.reminder)
        guard let rows else { throw LocalFailure("Reminders couldn’t load this list. Check the list in Reminders and try again.") }
        return rows.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    func createReminder(title: String, due: Date?, in id: String) throws {
        try Self.requireFullAccess(.reminder)
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw LocalFailure("Enter a title for the reminder.") }
        let list = try reminderList(id)
        guard list.allowsContentModifications else { throw LocalFailure("This list is read-only. Go back and choose a writable list.") }
        let reminder = EKReminder(eventStore: store)
        reminder.calendar = list
        reminder.title = name
        if let due {
            reminder.dueDateComponents = Calendar.current.dateComponents([.calendar, .timeZone, .year, .month, .day, .hour, .minute], from: due)
        }
        try store.save(reminder, commit: true)
    }

    private func reminderList(_ id: String) throws -> EKCalendar {
        guard let list = store.calendars(for: .reminder).first(where: { $0.calendarIdentifier == id }) else {
            throw LocalFailure("This list is no longer available. Go back and choose another list.")
        }
        return list
    }

    private static func title(_ text: String?, fallback: String) -> String {
        let cleaned = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return cleaned.isEmpty ? fallback : cleaned
    }

    private static func reminderChoice(_ reminder: EKReminder) -> OrganizerChoice {
        let name = title(reminder.title, fallback: "Untitled reminder")
        guard let parts = reminder.dueDateComponents else { return OrganizerChoice(title: name, detail: "", text: name) }
        var calendar = parts.calendar ?? .current
        if let zone = parts.timeZone { calendar.timeZone = zone }
        guard let due = calendar.date(from: parts) else { return OrganizerChoice(title: name, detail: "", text: name) }
        // Date-only reminders are not due at midnight. Keep their original calendar day.
        let format = Date.FormatStyle(date: .abbreviated, time: parts.hour == nil ? .omitted : .shortened, calendar: calendar, timeZone: calendar.timeZone)
        let detail = "Due " + due.formatted(format)
        return OrganizerChoice(title: name, detail: detail, text: "\(name) — \(detail)")
    }

    private func authorize(_ type: EKEntityType) async throws {
        try Task.checkCancellation()
        let status = EKEventStore.authorizationStatus(for: type)
        if status == .notDetermined || status == .writeOnly {
            let key = type == .event ? "NSCalendarsFullAccessUsageDescription" : "NSRemindersFullAccessUsageDescription"
            guard let usage = Bundle.main.object(forInfoDictionaryKey: key) as? String,
                  !usage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw LocalFailure("This version of Permuse isn’t configured to request access. Update the app and try again.")
            }
            do {
                if type == .event { _ = try await store.requestFullAccessToEvents() }
                else { _ = try await store.requestFullAccessToReminders() }
            } catch {
                try Task.checkCancellation()
                // Prefer actionable denial/restriction feedback to a low-level EventKit error.
                if EKEventStore.authorizationStatus(for: type) != .notDetermined { try Self.requireFullAccess(type) }
                throw LocalFailure("Access couldn’t be requested. Check Privacy & Security in Settings and try again. \(error.localizedDescription)")
            }
        }
        try Task.checkCancellation()
        try Self.requireFullAccess(type)
    }

    private static func requireFullAccess(_ type: EKEntityType) throws {
        let name = type == .event ? "Calendars" : "Reminders"
        switch EKEventStore.authorizationStatus(for: type) {
        case .fullAccess: return
        case .denied, .writeOnly:
            throw LocalFailure("To choose items, open Settings → Privacy & Security → \(name) and allow full access for Permuse. Then try again.")
        case .restricted:
            throw LocalFailure("Access to \(name) is restricted on this device. Check Screen Time or ask your device administrator.")
        case .notDetermined:
            throw LocalFailure("Access to \(name) wasn’t granted. Try again when you’re ready to choose items.")
        default:
            throw LocalFailure("\(name) is unavailable. Check your accounts in Settings and try again.")
        }
    }
}
