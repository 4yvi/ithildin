import AppKit
import CalendarCore
import EventKit
import SyncCore

/// The Calendar app keeps Google and Exchange in step with their servers already, so neither passwords nor keys are needed.
final class EventKitStore: CalendarStore, @unchecked Sendable {
    enum Problem: LocalizedError {
        case noCalendar

        var errorDescription: String? { "The calendar is not available" }
    }

    let queue = DispatchQueue(label: "ithildin.calendars", qos: .utility)
    /// Made when it is needed for the first time. Only used on `queue`.
    private var opened: EKEventStore?

    private var store: EKEventStore {
        if let opened { return opened }
        let store = EKEventStore()
        opened = store
        return store
    }

    // MARK: - Access

    var access: AccessState {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .granted
        case .notDetermined: .unknown
        default: .denied
        }
    }

    func requestAccess(_ done: @escaping @MainActor () -> Void) {
        let status = EKEventStore.authorizationStatus(for: .event)
        if status == .denied || status == .restricted {
            // The system asks only once. After that there is a switch.
            DispatchQueue.main.async {
                if let page = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                    NSWorkspace.shared.open(page)
                }
                done()
            }
            return
        }
        queue.async { [self] in
            store.requestFullAccessToEvents { [self] _, _ in
                // A store from before the answer may go on seeing nothing.
                queue.async { [self] in
                    opened = nil
                    DispatchQueue.main.async { done() }
                }
            }
        }
    }

    // MARK: - Reading

    func calendars() -> [CalendarInfo] {
        guard access == .granted else { return [] }
        return store.calendars(for: .event).map { calendar in
            CalendarInfo(
                id: calendar.calendarIdentifier, title: calendar.title, account: calendar.source?.title ?? "",
                isWork: calendar.source?.sourceType == .exchange, isWritable: calendar.allowsContentModifications
            )
        }
    }

    @MainActor
    func watch(_ onChange: @escaping @MainActor () -> Void) {
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { onChange() }
        }
    }

    private func calendar(_ id: String) throws -> EKCalendar {
        guard let calendar = store.calendar(withIdentifier: id) else { throw Problem.noCalendar }
        return calendar
    }

    /// The keys go into the marks of the mirrors: they have to be made exactly as CalMirror makes them.
    func events(in calendarID: String, from: Date, to: Date) throws -> [CalendarEvent] {
        let predicate = store.predicateForEvents(withStart: from, end: to, calendars: [try calendar(calendarID)])
        return store.events(matching: predicate).map(Self.plain)
    }

    private static func plain(_ event: EKEvent) -> CalendarEvent {
        let identifier: String = event.eventIdentifier ?? event.calendarItemIdentifier, start: Date = event.startDate
        let me = event.attendees?.first { $0.isCurrentUser }
        return CalendarEvent(
            id: identifier, key: "\(identifier)@\(Int(start.timeIntervalSince1970))", title: event.title ?? "",
            start: start, end: event.endDate, isAllDay: event.isAllDay, location: event.location, notes: event.notes,
            url: event.url, isBusy: event.availability != .free, isDeclined: me?.participantStatus == .declined,
            isCancelled: event.status == .canceled, attendees: event.attendees?.count,
            isRecurring: event.hasRecurrenceRules || event.isDetached
        )
    }

    // MARK: - Writing

    func create(_ draft: EventDraft, in calendarID: String) throws -> String {
        let event = EKEvent(eventStore: store)
        event.calendar = try calendar(calendarID)
        apply(draft, to: event)
        try store.save(event, span: .thisEvent, commit: true)
        return event.eventIdentifier ?? event.calendarItemIdentifier
    }

    /// The event as it is now, if it still is the copy that was planned to be written to.
    private func mirror(_ id: String, _ expected: MirrorReference) throws -> EKEvent {
        // `refresh` is false for an event that has been deleted meanwhile.
        guard let event = store.event(withIdentifier: id), event.refresh() else { throw NotOurs(.gone) }
        try MirrorCheck.check(Self.plain(event), in: event.calendar?.calendarIdentifier, is: expected)
        return event
    }

    func update(id: String, with draft: EventDraft, expecting: MirrorReference) throws {
        let event = try mirror(id, expecting)
        apply(draft, to: event)
        try store.save(event, span: .thisEvent, commit: true)
    }

    func delete(id: String, expecting: MirrorReference) throws {
        let event = try mirror(id, expecting)
        try store.remove(event, span: .thisEvent, commit: true)
    }

    private func apply(_ draft: EventDraft, to event: EKEvent) {
        event.title = draft.title
        event.startDate = draft.start
        event.endDate = draft.end
        event.isAllDay = draft.isAllDay
        event.location = draft.location
        event.notes = draft.notes
        event.url = draft.url
        event.availability = draft.isBusy ? .busy : .free
    }
}
