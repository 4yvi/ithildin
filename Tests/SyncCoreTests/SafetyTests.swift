import Foundation
import Testing
@testable import SyncCore

// Where we are more careful than CalMirror: nothing that somebody has made of a copy may be lost.

private extension CalendarEvent {
    mutating func move(hours: Double) { (start, end) = (start.addingTimeInterval(hours * 3600), end.addingTimeInterval(hours * 3600)) }
}

/// The owner copies a mirrored meeting, moves it and makes a dinner of it. The mark in the notes stays.
@Test(arguments: [false, true])
func aCopyOfACopyBelongsToTheOwner(first: Bool) throws {
    let desk = Desk()
    desk.add("c1", to: "corp", hours: 5) { $0.notes = "agenda" }
    desk.add("c2", to: "corp", hours: 9)
    try desk.run()
    let copy = try #require(desk.all("personal").first { $0.title == "Event c1" })
    desk.duplicate(copy.id, as: "dinner", in: "personal", first: first) {
        $0.title = "Dinner"
        $0.move(hours: 24)
    }
    let dinner = try #require(desk.all("personal").first { $0.id == "dinner" })
    func isThere() -> Bool { desk.all("personal").contains(dinner) }
    let report = try desk.pass()
    #expect(report.changes == 0 && report.corpToPersonal.skipped == 1 && report.total.strays == 0 && isThere())
    // The mirror goes on living its own life, and dies with its event.
    desk.store.modify(id: "c1") { $0.title = "Plan" }
    #expect(try desk.run() == SyncReport(changed: 1) && isThere())
    desk.store.remove(id: "c1")
    #expect(try desk.run() == SyncReport(removed: 1) && isThere())
    // Not even by the button for all of them, and never without a journal.
    desk.journal = Journal()
    #expect(try desk.run() == SyncReport(strays: 1) && isThere())
}

/// The same at the same time: only what we know, or what is empty, is a twin to be deleted.
@Test func aChangedTwinStays() throws {
    let desk = Desk()
    desk.add("c1", to: "corp", hours: 5)
    desk.add("p1", hours: 7)
    try desk.run()
    desk.duplicate("mirror-2", as: "mine", in: "personal", first: true) { $0.title = "Call Ann instead" }
    desk.duplicate("mirror-1", as: "bare", in: "corp") { _ in }
    desk.duplicate("mirror-1", as: "noted", in: "corp") { $0.location = "Room 5" }
    #expect(try desk.run() == SyncReport(removed: 1, strays: 2))
    #expect(desk.copies.map(\.id).sorted() == ["mine", "mirror-1", "mirror-2", "noted"])
    #expect(desk.copies.first { $0.id == "mine" }?.title == "Call Ann instead")
    // Only a click takes them, as many as were shown.
    #expect(throws: SyncError.tooMuch(SyncReport(removed: 2))) { try desk.removeStrays(limit: 1) }
    #expect(desk.copies.count == 4)
    #expect(try desk.removeStrays(limit: 2) == 2 && desk.copies.count == 2 && desk.run().isEmpty)
}

/// Copies left by CalMirror whose events were gone before we came.
@Test func strangersAreOnlyCounted() throws {
    let desk = Desk()
    desk.add("p1", hours: 7)
    desk.add("old", to: "corp", hours: 9) { ($0.title, $0.notes) = ("Busy", "[calmirror:p2c:0123456789abcdef]") }
    #expect(try desk.run(dryRun: true) == SyncReport(added: 1, strays: 1))
    for _ in 0..<3 { try desk.run() }
    #expect(desk.all("corp").contains { $0.id == "old" })
    #expect(try desk.removeStrays(limit: 1) == 1 && desk.run() == SyncReport())
}

/// A lost journal deletes nothing by itself, whatever has happened meanwhile.
@Test func withoutAJournalNothingIsDeleted() throws {
    for number in 0..<60 {
        var calendars = RandomCalendars(number), journal = Journal()
        let everything = SyncEngine.Consent(SyncReport(added: 10_000, changed: 10_000, removed: 10_000), repeats: true)
        func run() throws -> PassReport {
            try SyncEngine(store: calendars.store).run(
                personalID: "personal", corpID: "corp", settings: calendars.settings, journal: &journal, now: RandomCalendars.now, consent: everything
            )
        }
        _ = try run()
        calendars.live()
        journal = Journal()
        #expect(try run().total.removed == 0)
    }
}

/// People, repeating and a mark in the wrong calendar make it somebody's own event, for the plan and for the write.
@Test func eventsWithPeopleAreNoCopies() throws {
    for change in [{ (event: inout CalendarEvent) in event.attendees = 2 }, { $0.isRecurring = true }] {
        let desk = Desk()
        desk.add("c1", to: "corp", hours: 5)
        desk.add("c2", to: "corp", hours: 6)
        try desk.run()
        try desk.run()
        desk.store.modify(id: "mirror-1") {
            change(&$0)
            $0.title = "Mine"
        }
        // The event gets a copy again, the changed one stays.
        #expect(try desk.run() == SyncReport(added: 1) && desk.run() == SyncReport())
        desk.store.remove(id: "c1")
        desk.store.remove(id: "c2")
        try desk.run(SyncReport(removed: 2))
        #expect(desk.all("personal").map(\.title) == ["Mine"])
        #expect(try desk.removeAll() == 0)
    }
}

@Test func everyWriteLooksOnceMore() throws {
    let desk = Desk(), mark = "[calmirror:c2p:8d453cea4d1e2e6d]"
    let copy = desk.event("m", hours: 5) { $0.notes = "agenda\n\n" + mark }
    let expected = MirrorReference(direction: .corpToPersonal, hash: "8d453cea4d1e2e6d", calendarID: "personal", start: copy.start)
    func refusal(in calendar: String? = "personal", _ edit: (inout CalendarEvent) -> Void = { _ in }) -> NotOurs.Reason? {
        var event = copy
        edit(&event)
        do { try MirrorCheck.check(event, in: calendar, is: expected) } catch { return (error as? NotOurs)?.reason }
        return nil
    }
    #expect(refusal() == nil && refusal { ($0.title, $0.attendees) = ("Other", 0) } == nil)
    #expect(refusal(in: "corp") == .otherCalendar && refusal(in: nil) == .otherCalendar)
    #expect(refusal { $0.notes = "agenda" } == .otherMark && refusal { $0.notes = nil } == .otherMark)
    #expect(refusal { $0.notes = "[calmirror:p2c:8d453cea4d1e2e6d]" } == .otherMark)
    #expect(refusal { $0.notes = "[calmirror:c2p:0000000000000000]" } == .otherMark)
    #expect(refusal { $0.attendees = 1 } == .hasPeople && refusal { $0.isRecurring = true } == .repeats && refusal { $0.move(hours: 1) } == .otherStart)
    #expect(throws: NotOurs(.gone)) { try MirrorCheck.check(nil, in: nil, is: expected) }
}

/// The owner is faster than the pass: what has changed since the plan stays, the rest is done.
@Test func aChangeInTheMiddleOfAPassIsRespected() throws {
    let desk = Desk()
    for index in 0..<4 { desk.add("c\(index)", to: "corp", hours: Double(index + 5)) }
    try desk.run()
    desk.store.remove(id: "c0")
    desk.store.modify(id: "c1") { $0.title = "Plan" }
    let doomed = try #require(desk.all("personal").first { $0.title == "Event c0" }), renamed = try #require(desk.all("personal").first { $0.title == "Event c1" })
    desk.store.beforeCheck = {
        desk.store.modify(id: doomed.id) { ($0.title, $0.attendees) = ("Mine", 3) }
        desk.store.remove(id: renamed.id)
    }
    let report = try desk.pass()
    #expect(report.changes == 0 && report.corpToPersonal.skipped == 2)
    #expect(desk.all("personal").first { $0.id == doomed.id }?.title == "Mine")
}

// MARK: - Servers

@Test func aServerWithoutMarksStopsTheSync() throws {
    let desk = Desk()
    desk.store.stripsMarks = true
    desk.add("p1", hours: 5)
    desk.add("p2", hours: 6)
    try desk.run()
    for _ in 0..<3 { #expect(throws: SyncError.marksLost(2)) { try desk.run(repeats: true) } }
    #expect(desk.all("corp").count == 2)
    // The marks go later, after we have read them back: one question, then the end of it.
    let late = Desk()
    late.add("p1", hours: 5)
    for round in 0..<2 {
        #expect(try late.run(repeats: round > 0).added == 1 && late.run().isEmpty)
        for copy in late.copies { late.store.modify(id: copy.id) { $0.notes = nil } }
        if round == 0 { #expect(throws: SyncError.tooMuch(SyncReport(added: 1), because: .copiesGone)) { try late.run() } }
    }
    #expect(throws: SyncError.marksLost(1)) { try late.run(repeats: true) }
    #expect(late.all("corp").count == 2)
    // Not a word about it while the marks are there, two blocks at the same time or not.
    let usual = Desk()
    usual.add("p1", hours: 5)
    usual.add("p2", hours: 5)
    try usual.run()
    usual.store.remove(id: "mirror-1")
    #expect(throws: SyncError.tooMuch(SyncReport(added: 1), because: .copiesGone)) { try usual.run() }
    #expect(try usual.run(repeats: true).added == 1 && usual.run().isEmpty)
    // Later the calendar is known to keep them, and a deleted copy just comes back.
    usual.store.remove(id: "mirror-2")
    #expect(try usual.run().added == 1)
}

/// Half of the copies are not there while the account is being loaded. They are made again, and the twins go by themselves.
@Test func aHalfReadCalendarHeals() throws {
    let desk = Desk()
    for index in 0..<10 { desk.add("c\(index)", to: "corp", hours: Double(index + 5)) }
    try desk.run()
    try desk.run()
    let hidden = Set(desk.copies.prefix(4).map(\.id))
    desk.store.hides = { hidden.contains($0.id) }
    #expect(try desk.run() == SyncReport(added: 4))
    desk.store.hides = { _ in false }
    #expect(try desk.run() == SyncReport(removed: 4) && desk.copies.count == 10 && desk.run().isEmpty)
}

@Test func otherNamesOfTheSameEvents() throws {
    let desk = Desk()
    for index in 0..<3 {
        desk.add("c\(index)", to: "corp", hours: Double(index + 5))
        desk.add("p\(index)", hours: Double(index + 15))
    }
    try desk.run()
    desk.store.rename()
    #expect(try desk.run().isEmpty)
    desk.store.remove(id: "c0'")
    desk.store.remove(id: "p0'")
    #expect(try desk.run() == SyncReport(removed: 2))
    // Renamed and orphaned between two runs: an empty block goes, a copy with contents waits for a click.
    desk.store.rename()
    desk.store.remove(id: "c1''")
    desk.store.remove(id: "p1''")
    #expect(try desk.run() == SyncReport(removed: 1, strays: 1))
}

/// Events that last all day begin at another moment after a journey.
@Test func daysAreComparedAsDays() {
    let desk = Desk(), start = Calendar.current.startOfDay(for: RandomCalendars.now)
    var journal = Journal()
    for (hash, hours) in [("a", -7.0), ("b", 7.0)] {
        let copy = MirrorReference(direction: .corpToPersonal, hash: hash, calendarID: "personal", start: start.addingTimeInterval(hours * 3600))
        journal.note(copy, id: "m", isAllDay: true, wasSeen: true)
    }
    let event = desk.event("m", hours: 0) { ($0.start, $0.isAllDay) = (start, true) }
    #expect(journal.entry(.corpToPersonal, "b", in: "personal")?.isAtStart(of: event) == true)
    #expect(journal.entry(.corpToPersonal, "a", in: "personal")?.isAtStart(of: event) == false)
    #expect(journal.entry(.corpToPersonal, "b", in: "other") == nil && journal.entry(.personalToCorp, "b", in: "personal") == nil)
}

// MARK: - Lost events

@Test func anEmptyCalendarAsks() throws {
    let desk = Desk()
    for index in 0..<3 { desk.add("c\(index)", to: "corp", hours: Double(index + 5)) }
    desk.add("p", hours: 2)
    try desk.run()
    desk.store.hides = { $0.id.hasPrefix("c") }
    let lost = SyncReport(removed: 3)
    #expect(throws: SyncError.tooMuch(lost, because: .sourcesGone)) { try desk.run() }
    #expect(desk.copies.count == 4)
    // It was only being loaded.
    desk.store.hides = { _ in false }
    #expect(try desk.run().isEmpty)
    desk.store.hides = { $0.id.hasPrefix("c") }
    #expect(try desk.run(lost) == lost && desk.run().isEmpty)
}

@Test func losingMostOfACalendarAsks() throws {
    for (count, lost, asks) in [(11, 6, true), (12, 6, false), (8, 5, false), (30, 14, false), (30, 16, true)] {
        let desk = Desk()
        for index in 0..<count { desk.add("c\(index)", to: "corp", hours: Double(index + 5)) }
        try desk.run(SyncReport(added: count))
        for index in 0..<lost { desk.store.remove(id: "c\(index)") }
        let plan = SyncReport(removed: lost)
        if asks { #expect(throws: SyncError.tooMuch(plan, because: .sourcesGone)) { try desk.run() } }
        #expect(try desk.run(asks ? plan : SyncReport()) == plan, "\(count) \(lost)")
    }
}

/// Five weeks of work days, once with a server that keeps the past and once with one that does not, and a direction that is
/// switched off on the way: not one question.
@Test(arguments: [true, false])
func aWorkWeekMayEnd(keepsPast: Bool) throws {
    let desk = Desk()
    for day in 0..<33 where day % 7 < 5 {
        for hour in 0..<2 { desk.add("c\(day)-\(hour)", to: "corp", hours: Double(day * 24 + hour * 3)) }
    }
    desk.add("p", hours: 24 * 34)
    try desk.run(SyncReport(added: 100))
    for step in 0..<(5 * 7 * 2) {
        desk.now = RandomCalendars.now.addingTimeInterval(Double(step) * 12 * 3600)
        if !keepsPast { for event in desk.all("corp") where event.end < desk.now && !event.isMirror && event.id != "c32-1" { desk.store.remove(id: event.id) } }
        if step == 20 { desk.settings.corpToPersonal = false }
        if step == 24 { desk.settings.corpToPersonal = true }
        #expect(throws: Never.self) { try desk.run() }
    }
}

// MARK: - Everything together

/// Whatever people do with the copies, no pass touches an event that is not a copy in its place.
@Test func theEventsOfTheOwnerNeverChange() throws {
    var kept = 0
    for number in 0..<200 {
        var calendars = RandomCalendars(number), journal = Journal(), own: [String: CalendarEvent] = [:]
        let store = calendars.store
        for round in 0..<4 {
            for calendar in ["personal", "corp"] {
                for (index, event) in (store.events[calendar] ?? []).enumerated() where event.isMirror && own[event.id] == nil && index % 4 == 0 {
                    var mine = event
                    mine.id = "own-\(number)-\(round)-\(calendar)-\(index)"
                    mine.title = "Made of a copy"
                    switch (number + round + index / 4) % 4 {
                    case 0: mine.move(hours: mine.isAllDay ? 24 : 1)
                    case 1: mine.attendees = 2
                    case 2: mine.isRecurring = true
                    // At the same time, but with something in it. The mirror itself is still there.
                    default: mine.location = "Somewhere"
                    }
                    own[mine.id] = mine
                    store.add(mine, to: calendar)
                }
            }
            // The only copy at the time of the event is its mirror, whatever is in it.
            for (id, event) in own where event.location == "Somewhere" {
                let others = ["personal", "corp"].flatMap { store.events[$0] ?? [] }.filter { $0.id != id && own[$0.id] == nil }
                if !others.contains(where: { $0.notes == event.notes && $0.start == event.start }) { own[id] = nil }
            }
            if round == 2 { journal = Journal() }
            _ = try SyncEngine(store: store).run(
                personalID: "personal", corpID: "corp", settings: calendars.settings, journal: &journal, now: RandomCalendars.now,
                consent: .init(SyncReport(added: 10_000, changed: 10_000, removed: 10_000), repeats: true)
            )
            let all = Dictionary((store.events["personal"] ?? []).map { ($0.id, $0) } + (store.events["corp"] ?? []).map { ($0.id, $0) }) { first, _ in first }
            for (id, event) in own { #expect(all[id] == event, "\(id)") }
            kept = max(kept, own.count)
            // Only the events, not what the owner has made: those are compared above.
            let before = own.values.map { $0 }
            calendars.live()
            for event in before {
                let isInCorp = event.id.contains("-corp-")
                store.remove(id: event.id)
                store.remove(id: event.id + "-twin")
                store.add(event, to: isInCorp ? "corp" : "personal")
            }
        }
    }
    #expect(kept > 5)
}
