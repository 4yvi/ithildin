import Foundation
@testable import SyncCore

/// Two calendars, the engine and its memory.
final class Desk {
    let store: InMemoryStore
    var settings = SyncSettings()
    var journal = Journal()
    var now = RandomCalendars.now

    init(_ store: InMemoryStore = InMemoryStore()) { self.store = store }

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
    func run(_ allowed: SyncReport? = nil, dryRun: Bool = false) throws -> SyncReport { try pass(allowed, dryRun: dryRun).total }

    /// - Parameter allowed: the owner looks at the plan and agrees when these are its numbers.
    func pass(_ allowed: SyncReport? = nil, dryRun: Bool = false) throws -> PassReport {
        let plan = try engine.run(personalID: "personal", corpID: "corp", settings: settings, journal: &journal, now: now, dryRun: true)
        if dryRun { return plan }
        return try allowed == plan.total ? agree() : pass(consent: .init())
    }

    func pass(consent: SyncEngine.Consent) throws -> PassReport {
        try asking { try engine.run(personalID: "personal", corpID: "corp", settings: settings, journal: &journal, now: now, consent: consent) }
    }

    /// Whatever there is to be done, the owner has seen it.
    @discardableResult
    func agree() throws -> PassReport {
        try answering { try engine.run(personalID: "personal", corpID: "corp", settings: settings, journal: &journal, now: now, consent: $0) }
    }

    var engine: SyncEngine { SyncEngine(store: store) }

    func mirrors() throws -> (ours: [SyncCopy], others: Int) {
        try engine.mirrors(personalID: "personal", corpID: "corp", settings: settings, journal: journal, now: now)
    }

    func remove(_ copies: [SyncCopy]) throws -> Int { try engine.remove(copies, journal: &journal).count }
    func removeAll() throws -> Int { try remove(mirrors().ours) }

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

/// What the owner is asked, without the details.
enum Asked: Error, Equatable {
    case tooMuch(SyncReport, because: HoldReason = .large)
}

/// The owner says yes to every question.
func answering(_ run: (SyncEngine.Consent) throws -> PassReport) throws -> PassReport {
    var consent = SyncEngine.Consent()
    while true { do { return try run(consent) } catch let held as Held { consent = held.consent } }
}

func asking<Answer>(_ action: () throws -> Answer) throws -> Answer {
    do { return try action() } catch let held as Held { throw Asked.tooMuch(held.report.total, because: held.reason) }
}
