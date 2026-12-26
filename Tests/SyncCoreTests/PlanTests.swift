import Foundation
import Testing
@testable import SyncCore

/// A pass whose plan the owner has seen.
private func agreed(
    _ store: InMemoryStore, _ settings: SyncSettings, _ journal: inout Journal, beforeWrite: () throws -> Void = {}
) throws -> PassReport {
    let engine = SyncEngine(store: store), now = RandomCalendars.now
    return try answering {
        try engine.run(
            personalID: "personal", corpID: "corp", settings: settings, journal: &journal, now: now, consent: $0, beforeWrite: beforeWrite
        )
    }
}

/// 299 pairs of calendars, three runs each with changes in between. The engine of CalMirror 0.1.0 has written exactly the
/// same 8283 things in the same order: this number is the digest of its own log.
@Test func writesWhatCalMirrorWrote() throws {
    var digests: [String] = [], writes = 0
    // In 129 a work event of its own is called "Busy" too, on the day of a block that has just been deleted. It looks like the
    // block without its mark, so we ask where CalMirror makes another one.
    for number in 0..<300 where number != 129 {
        var calendars = RandomCalendars(number)
        var journal = Journal()
        for _ in 0..<3 {
            _ = try agreed(calendars.store, calendars.settings, &journal)
            calendars.live()
        }
        writes += calendars.store.log.count
        digests.append(calendars.digest)
    }
    var total: UInt64 = 0xcbf2_9ce4_8422_2325
    for byte in digests.joined(separator: " ").utf8 { total = (total ^ UInt64(byte)) &* 0x100_0000_01b3 }
    #expect(digests[0] == "daac399ed660b54d" && digests[1] == "1a8eba89e9d9d20a")
    #expect(writes == 8283 && String(total, radix: 16) == "1f2c570dd0ed0237")
}

/// The calendars as CalMirror has left them, marks and all.
@Test func findsNothingToDoAfterCalMirror() throws {
    let store = InMemoryStore(), day = Date(timeIntervalSince1970: 1_800_086_400), later = day.addingTimeInterval(3600)
    let end = later.addingTimeInterval(1800), link = URL(string: "https://calls.example/5")
    store.add(CalendarEvent(id: "p1", key: "p1@1800086400", title: "Dentist", start: day, end: later, location: "Clinic"), to: "personal")
    store.add(CalendarEvent(
        id: "m1", key: "m1@1800086400", title: "Busy", start: day, end: later, notes: "[calmirror:p2c:18301de691bdbaed]"
    ), to: "corp")
    store.add(CalendarEvent(id: "c1", key: "c1@1800090000", title: "Plan", start: later, end: end, notes: "agenda", url: link), to: "corp")
    store.add(CalendarEvent(
        id: "m2", key: "m2@1800090000", title: "Plan", start: later, end: end, notes: "agenda\r\n\r\n[calmirror:c2p:8d453cea4d1e2e6d]\r\n"
    ), to: "personal")
    // With an empty journal, as at the takeover, and again with the one that comes out of it.
    var journal = Journal()
    for _ in 0..<2 {
        let report = try SyncEngine(store: store).run(
            personalID: "personal", corpID: "corp", settings: SyncSettings(), journal: &journal, now: RandomCalendars.now
        )
        #expect(report.total == SyncReport() && report.personalToCorp.skipped == 0 && store.log.isEmpty && !journal.isEmpty)
    }
}

/// Wherever a run breaks off, the next one ends with the same calendars, and nothing is there twice.
@Test func anInterruptedRunLeavesNoTwins() throws {
    func contents(_ store: InMemoryStore) -> [String] {
        ["personal", "corp"].flatMap { calendar in
            (store.events[calendar] ?? []).map { "\(calendar) \($0.title) \($0.start) \($0.end) \($0.notes ?? "")" }.sorted()
        }
    }
    for number in 0..<20 {
        let whole = RandomCalendars(number)
        func run(_ store: InMemoryStore, _ journal: inout Journal, beforeWrite: () throws -> Void = {}) throws -> PassReport {
            try agreed(store, whole.settings, &journal, beforeWrite: beforeWrite)
        }
        var clean = Journal()
        let writes = try run(whole.store, &clean).changes
        for stop in 0..<writes {
            // The calendar itself fails, or somebody says stop.
            let failing = RandomCalendars(number), stopped = RandomCalendars(number)
            var journals = [Journal(), Journal()]
            failing.store.writesLeft = stop
            #expect(throws: InMemoryStore.Broken.self) { try run(failing.store, &journals[0]) }
            failing.store.writesLeft = .max
            #expect(throws: CancellationError.self) {
                try run(stopped.store, &journals[1]) { if stopped.store.log.count == stop { throw CancellationError() } }
            }
            // The app itself may have been killed, then its journal is the old one.
            for (store, journal) in [(failing.store, journals[0]), (stopped.store, stop % 2 == 0 ? Journal() : journals[1])] {
                var journal = journal
                #expect(store.log.count == stop)
                #expect(try run(store, &journal).changes == writes - stop && contents(store) == contents(whole.store))
                #expect(try run(store, &journal).changes == 0)
            }
        }
    }
}

/// Nothing of a personal event but its time can be read at work, whatever is in it.
@Test func workSeesOnlyThatTheTimeIsTaken() throws {
    let store = InMemoryStore(), start = RandomCalendars.now.addingTimeInterval(86400), secret = "Secret"
    store.add(CalendarEvent(
        id: secret, key: secret, title: secret, start: start, end: start.addingTimeInterval(3600), location: secret, notes: secret,
        url: URL(string: "https://\(secret).example"), attendees: 3
    ), to: "personal")
    var journal = Journal()
    func run() throws {
        _ = try SyncEngine(store: store).run(
            personalID: "personal", corpID: "corp", settings: SyncSettings(), journal: &journal, now: RandomCalendars.now
        )
    }
    try run()
    let copy = try #require(store.events["corp"]?.first)
    #expect(copy.title == "Busy" && copy.start == start && copy.isBusy)
    #expect(copy.location == nil && copy.url == nil && copy.attendees == nil)
    #expect(copy.notes?.wholeMatch(of: /\[calmirror:p2c:[0-9a-f]{16}\]/) != nil)
    #expect(!store.log.joined().contains(secret))
    // Nor is it written down on this Mac.
    #expect(try !String(decoding: JSONEncoder().encode(journal), as: UTF8.self).contains(secret))
    // What a draft can carry at all. A new field has to be thought about here.
    let draft = EventDraft(title: "", start: start, end: start, isAllDay: false)
    #expect(Mirror(reflecting: draft).children.compactMap(\.label) == ["title", "start", "end", "isAllDay", "location", "notes", "url", "isBusy"])
}

/// More than 25 at once only with a click, and only as many as were on the screen.
@Test func manyChangesNeedAnAnswer() throws {
    let desk = Desk()
    for index in 0..<26 { desk.add("p\(index)", hours: Double(index + 1)) }
    let plan = SyncReport(added: 26)
    #expect(try desk.run(dryRun: true) == plan)
    #expect(throws: Asked.tooMuch(plan)) { try desk.run() }
    desk.add("p26", hours: 27)
    #expect(throws: Asked.tooMuch(SyncReport(added: 27))) { try desk.run(plan) }
    // As many, but another one: agreed is to the plan, not to the number.
    let seen = try desk.pass(dryRun: true).plan
    desk.store.modify(id: "p3") { $0.end.addTimeInterval(600) }
    #expect(throws: Asked.tooMuch(SyncReport(added: 27))) { try desk.pass(consent: .init(seen, to: [.large])) }
    #expect(desk.store.log.isEmpty && desk.journal.isEmpty)
    #expect(try desk.run(SyncReport(added: 27)).added == 27)

    desk.settings.blockTitle = "Taken"
    #expect(throws: Asked.tooMuch(SyncReport(changed: 27))) { try desk.run() }
    desk.settings.blockTitle = "Busy"
    desk.store.remove(id: "p0")
    desk.store.remove(id: "p1")
    #expect(try desk.run().removed == 2)
    // Exactly 25 are still usual.
    desk.settings.blockTitle = "Taken"
    #expect(try desk.run().changed == 25)
    #expect(try desk.removeAll() == 25 && desk.copies.isEmpty)
    // Removed by hand they may come back without a question.
    #expect(try desk.run().added == 25)
}
