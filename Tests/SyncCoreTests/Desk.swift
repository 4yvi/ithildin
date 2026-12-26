import Foundation
@testable import SyncCore

/// Two calendars, the engine and its memory.
final class Desk {
    let store = InMemoryStore()
    var settings = SyncSettings()
    var journal = Journal()
    var now = RandomCalendars.now

    func event(_ id: String, hours: Double, _ edit: (inout CalendarEvent) -> Void = { _ in }) -> CalendarEvent {
        let start = RandomCalendars.now.addingTimeInterval(hours * 3600)
        var event = CalendarEvent(
            id: id, key: "\(id)@\(Int(start.timeIntervalSince1970))", title: "Event \(id)", start: start, end: start.addingTimeInterval(1800)
        )
        edit(&event)
        return event
    }

    func add(_ id: String, to calendar: String = "personal", hours: Double, _ edit: (inout CalendarEvent) -> Void = { _ in }) {
        store.add(event(id, hours: hours, edit), to: calendar)
    }

    @discardableResult
    func run(_ allowed: SyncReport = SyncReport(), repeats: Bool = false, dryRun: Bool = false) throws -> SyncReport {
        try pass(allowed, repeats: repeats, dryRun: dryRun).total
    }

    func pass(_ allowed: SyncReport = SyncReport(), repeats: Bool = false, dryRun: Bool = false) throws -> PassReport {
        try SyncEngine(store: store).run(
            personalID: "personal", corpID: "corp", settings: settings, journal: &journal, now: now, dryRun: dryRun,
            consent: .init(allowed, repeats: repeats)
        )
    }

    func removeAll(limit: Int = .max) throws -> Int {
        try SyncEngine(store: store).removeAllMirrors(
            personalID: "personal", corpID: "corp", settings: settings, journal: &journal, now: now, limit: limit
        )
    }

    func removeStrays(limit: Int) throws -> Int {
        try SyncEngine(store: store).removeStrays(personalID: "personal", corpID: "corp", settings: settings, journal: &journal, now: now, limit: limit)
    }

    func all(_ calendar: String) -> [CalendarEvent] { store.events[calendar] ?? [] }
    var copies: [CalendarEvent] { (all("personal") + all("corp")).filter(\.isMirror) }

    /// The owner copies an event together with its mark.
    func duplicate(_ id: String, as new: String, in calendar: String, first: Bool = false, _ edit: (inout CalendarEvent) -> Void) {
        guard var event = all(calendar).first(where: { $0.id == id }) else { return }
        event.id = new
        edit(&event)
        let rest = all(calendar)
        for event in rest where first { store.remove(id: event.id) }
        store.add(event, to: calendar)
        for event in rest where first { store.add(event, to: calendar) }
    }
}
