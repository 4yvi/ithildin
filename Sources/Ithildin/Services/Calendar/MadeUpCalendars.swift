import CalendarCore
import Foundation
import SyncCore

/// Calendars that are only in the memory: for debugging with `ITHILDIN_HOME`, and for the tests. Without the file there is
/// no access, just as on a Mac whose owner has not allowed it.
///
///     {"calendars": [{"id": "work", "title": "Work", "isWork": true}],
///      "events": [{"calendar": "work", "title": "Standup", "inMinutes": 10, "minutes": 30, "notes": "…", "url": "…"}]}
final class MadeUpCalendars: CalendarStore, @unchecked Sendable {
    let queue = DispatchQueue(label: "ithildin.made-up-calendars")
    private let lock = NSLock()
    private var list: [CalendarInfo]
    private var kept: [String: [CalendarEvent]] = [:]
    private var state: AccessState
    private var count = 0
    @MainActor private var watchers: [@MainActor () -> Void] = []

    init(_ list: [CalendarInfo] = [], access: AccessState = .granted) {
        self.list = list
        state = access
    }

    convenience init(file: URL, now: Date = Date()) {
        guard let data = try? Data(contentsOf: file), let day = try? JSONDecoder().decode(Day.self, from: data) else {
            self.init(access: .denied)
            return
        }
        self.init(day.calendars.map { CalendarInfo(id: $0.id, title: $0.title, isWork: $0.isWork ?? false) })
        for (index, item) in day.events.enumerated() {
            // From a whole minute, like the events of people.
            let minute = (now.timeIntervalSince1970 / 60).rounded(.down) * 60
            let start = Date(timeIntervalSince1970: minute + Double(item.inMinutes * 60)), id = "made-up-\(index)"
            add(CalendarEvent(
                id: id, key: "\(id)@\(Int(start.timeIntervalSince1970))", title: item.title, start: start,
                end: start.addingTimeInterval(Double(item.minutes * 60)), location: item.location, notes: item.notes,
                url: item.url.flatMap(URL.init(string:)), attendees: item.attendees
            ), to: item.calendar)
        }
    }

    private struct Day: Decodable {
        struct Item: Decodable {
            var calendar, title: String
            var inMinutes, minutes: Int
            var location, notes, url: String?
            var attendees: Int?
        }

        struct Place: Decodable {
            var id, title: String
            var isWork: Bool?
        }

        var calendars: [Place]
        var events: [Item]
    }

    // MARK: - Changes from outside

    func add(_ event: CalendarEvent, to calendar: String) { lock.withLock { kept[calendar, default: []].append(event) } }
    func all(in calendar: String) -> [CalendarEvent] { lock.withLock { kept[calendar] ?? [] } }

    func set(access: AccessState) { lock.withLock { state = access } }

    @MainActor func changed() { watchers.forEach { $0() } }

    // MARK: - CalendarStore

    var access: AccessState { lock.withLock { state } }
    func requestAccess(_ done: @escaping @MainActor () -> Void) { DispatchQueue.main.async { done() } }
    func calendars() -> [CalendarInfo] { lock.withLock { state == .granted ? list : [] } }
    @MainActor func watch(_ onChange: @escaping @MainActor () -> Void) { watchers.append(onChange) }

    func events(in calendarID: String, from: Date, to: Date) throws -> [CalendarEvent] {
        lock.withLock { (kept[calendarID] ?? []).filter { $0.end > from && $0.start < to } }
    }

    func create(_ draft: EventDraft, in calendarID: String) throws -> String {
        lock.withLock {
            count += 1
            let id = "copy-\(count)"
            kept[calendarID, default: []].append(Self.event(id, draft))
            return id
        }
    }

    /// Called with the lock.
    private func check(_ id: String, _ expected: MirrorReference) throws {
        let place = kept.first { $0.value.contains { $0.id == id } }
        try MirrorCheck.check(place?.value.first { $0.id == id }, in: place?.key, is: expected)
    }

    func update(id: String, with draft: EventDraft, expecting: MirrorReference) throws {
        try lock.withLock {
            try check(id, expecting)
            for (calendar, events) in kept {
                if let index = events.firstIndex(where: { $0.id == id }) { kept[calendar]?[index] = Self.event(id, draft) }
            }
        }
    }

    func delete(id: String, expecting: MirrorReference) throws {
        try lock.withLock {
            try check(id, expecting)
            for calendar in kept.keys { kept[calendar]?.removeAll { $0.id == id } }
        }
    }

    /// Somebody else changes or deletes events.
    func edit(in calendar: String, _ change: (inout [CalendarEvent]) -> Void) { lock.withLock { change(&kept[calendar, default: []]) } }

    private static func event(_ id: String, _ draft: EventDraft) -> CalendarEvent {
        CalendarEvent(
            id: id, key: "\(id)@\(Int(draft.start.timeIntervalSince1970))", title: draft.title, start: draft.start, end: draft.end,
            isAllDay: draft.isAllDay, location: draft.location, notes: draft.notes, url: draft.url, isBusy: draft.isBusy
        )
    }
}
