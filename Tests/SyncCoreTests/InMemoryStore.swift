import Foundation
@testable import SyncCore

/// Minimal calendar database for tests. Writes down what is written.
final class InMemoryStore: EventStoring {
    struct Broken: Error {}

    private(set) var events: [String: [CalendarEvent]] = [:]   // calendarID -> events
    private(set) var log: [String] = []
    /// The write after so many ones fails.
    var writesLeft = Int.max
    private var counter = 0

    @discardableResult
    func add(_ event: CalendarEvent, to calendarID: String) -> String {
        events[calendarID, default: []].append(event)
        return event.id
    }

    func events(in calendarID: String, from: Date, to: Date) throws -> [CalendarEvent] {
        return (events[calendarID] ?? []).filter { $0.end > from && $0.start < to }
    }

    private func write(_ name: String, _ id: String, _ draft: EventDraft? = nil) throws {
        if writesLeft == 0 { throw Broken() }
        writesLeft -= 1
        let text = draft.map { draft in
            let times = [draft.start, draft.end].map { String(Int($0.timeIntervalSince1970)) }
            let texts = [draft.location, draft.notes, draft.url?.absoluteString].map { $0 ?? "nil" }
            return ([draft.title] + times + texts + [String(draft.isAllDay), String(draft.isBusy)]).joined(separator: "|")
        }
        log.append([name, id, text ?? ""].joined(separator: " "))
    }

    func create(_ draft: EventDraft, in calendarID: String) throws -> String {
        try write("create", calendarID, draft)
        counter += 1
        let id = "mirror-\(counter)"
        events[calendarID, default: []].append(CalendarEvent(
            id: id, key: id, title: draft.title, start: draft.start, end: draft.end,
            isAllDay: draft.isAllDay, location: draft.location, notes: draft.notes,
            url: draft.url, isBusy: draft.isBusy))
        return id
    }

    func update(id: String, with draft: EventDraft) throws {
        try write("update", id, draft)
        modify(id: id) { event in
            event.title = draft.title
            event.start = draft.start
            event.end = draft.end
            event.isAllDay = draft.isAllDay
            event.location = draft.location
            event.notes = draft.notes
            event.isBusy = draft.isBusy
        }
    }

    func delete(id: String) throws {
        try write("delete", id)
        remove(id: id)
    }

    func remove(id: String) {
        for calendar in events.keys { events[calendar]?.removeAll { $0.id == id } }
    }

    func modify(id: String, _ change: (inout CalendarEvent) -> Void) {
        for (calendar, list) in events {
            if let index = list.firstIndex(where: { $0.id == id }) { change(&events[calendar]![index]) }
        }
    }
}
