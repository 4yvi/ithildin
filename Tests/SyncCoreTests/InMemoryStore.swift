import Foundation
@testable import SyncCore

/// Minimal calendar database for tests. Writes down what is written, and can do what real servers do.
final class InMemoryStore: EventStoring {
    struct Broken: Error {}

    private(set) var events: [String: [CalendarEvent]] = [:]   // calendarID -> events
    private(set) var log: [String] = []
    /// The write after so many ones fails.
    var writesLeft = Int.max
    /// The server takes the mark out of everything new.
    var stripsMarks = false
    /// What a reading leaves out, as while an account is being loaded.
    var hides: (CalendarEvent) -> Bool = { _ in false }
    /// Called before a write looks at its event: somebody else may have been faster.
    var beforeCheck: () -> Void = {}
    private var counter = 0

    @discardableResult
    func add(_ event: CalendarEvent, to calendarID: String) -> String {
        events[calendarID, default: []].append(event)
        return event.id
    }

    func events(in calendarID: String, from: Date, to: Date) throws -> [CalendarEvent] {
        return (events[calendarID] ?? []).filter { $0.end > from && $0.start < to && !hides($0) }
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
            isAllDay: draft.isAllDay, location: draft.location, notes: stripsMarks ? nil : draft.notes,
            url: draft.url, isBusy: draft.isBusy))
        return id
    }

    private func check(_ id: String, _ expected: MirrorReference) throws {
        beforeCheck()
        let place = events.first { $0.value.contains { $0.id == id } }
        try MirrorCheck.check(place?.value.first { $0.id == id }, in: place?.key, is: expected)
    }

    func update(id: String, with draft: EventDraft, expecting: MirrorReference) throws {
        try check(id, expecting)
        try write("update", id, draft)
        modify(id: id) { event in
            event.title = draft.title
            event.start = draft.start
            event.end = draft.end
            event.isAllDay = draft.isAllDay
            event.location = draft.location
            event.notes = draft.notes
            event.url = draft.url
            event.isBusy = draft.isBusy
        }
    }

    func delete(id: String, expecting: MirrorReference) throws {
        try check(id, expecting)
        try write("delete", id)
        remove(id: id)
    }

    func remove(id: String) {
        for calendar in events.keys { events[calendar]?.removeAll { $0.id == id } }
    }

    /// The server gives everything another name.
    func rename() {
        for calendar in events.keys { events[calendar] = events[calendar]?.map { event in
            var event = event
            event.id += "'"
            return event
        } }
    }

    func modify(id: String, _ change: (inout CalendarEvent) -> Void) {
        for (calendar, list) in events {
            if let index = list.firstIndex(where: { $0.id == id }) { change(&events[calendar]![index]) }
        }
    }
}
