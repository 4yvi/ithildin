import Foundation
import Testing
@testable import SyncCore

private let all = SyncReport(added: 10_000, changed: 10_000, removed: 10_000)

/// 300 pairs of calendars, three runs each with changes in between. The engine of CalMirror 0.1.0 has written exactly the
/// same 11441 things in the same order: this number is the digest of its own log.
@Test func writesWhatCalMirrorWrote() throws {
    var digests: [String] = [], writes = 0
    for number in 0..<300 {
        var calendars = RandomCalendars(number)
        let engine = SyncEngine(store: calendars.store)
        for _ in 0..<3 {
            _ = try engine.run(personalID: "personal", corpID: "corp", settings: calendars.settings, now: RandomCalendars.now, allowed: all)
            calendars.live()
        }
        writes += calendars.store.log.count
        digests.append(calendars.digest)
    }
    var total: UInt64 = 0xcbf2_9ce4_8422_2325
    for byte in digests.joined(separator: " ").utf8 { total = (total ^ UInt64(byte)) &* 0x100_0000_01b3 }
    #expect(digests[0] == "ec7f40b14356b024" && digests[1] == "677e34ca6d15dbe1")
    #expect(writes == 11441 && String(total, radix: 16) == "e748ec3d7cdf22b1")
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
    let report = try SyncEngine(store: store).run(personalID: "personal", corpID: "corp", settings: SyncSettings(), now: RandomCalendars.now)
    #expect(report.changes == 0 && store.log.isEmpty)
}

/// Wherever a run breaks off, the next one ends with the same calendars, and nothing is there twice.
@Test func anInterruptedRunLeavesNoTwins() throws {
    func contents(_ store: InMemoryStore) -> [String] {
        ["personal", "corp"].flatMap { calendar in
            (store.events[calendar] ?? []).map { "\(calendar) \($0.title) \($0.start) \($0.end) \($0.notes ?? "")" }.sorted()
        }
    }
    for number in 0..<20 {
        let whole = RandomCalendars(number), now = RandomCalendars.now
        func run(_ store: InMemoryStore, beforeWrite: () throws -> Void = {}) throws -> PassReport {
            try SyncEngine(store: store).run(
                personalID: "personal", corpID: "corp", settings: whole.settings, now: now, allowed: all, beforeWrite: beforeWrite
            )
        }
        let writes = try run(whole.store).changes
        for stop in 0..<writes {
            // The calendar itself fails, or somebody says stop.
            let failing = RandomCalendars(number), stopped = RandomCalendars(number)
            failing.store.writesLeft = stop
            #expect(throws: InMemoryStore.Broken.self) { try run(failing.store) }
            failing.store.writesLeft = .max
            #expect(throws: CancellationError.self) {
                try run(stopped.store) { if stopped.store.log.count == stop { throw CancellationError() } }
            }
            for store in [failing.store, stopped.store] {
                #expect(store.log.count == stop)
                #expect(try run(store).changes == writes - stop && contents(store) == contents(whole.store))
                #expect(try run(store).changes == 0)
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
    func run() throws { _ = try SyncEngine(store: store).run(personalID: "personal", corpID: "corp", settings: SyncSettings(), now: RandomCalendars.now) }
    try run()
    let copy = try #require(store.events["corp"]?.first)
    #expect(copy.title == "Busy" && copy.start == start && copy.isBusy)
    #expect(copy.location == nil && copy.url == nil && copy.attendees == nil)
    #expect(copy.notes?.wholeMatch(of: /\[calmirror:p2c:[0-9a-f]{16}\]/) != nil)
    #expect(!store.log.joined().contains(secret))
    // Somebody has written into the copy: it is cleaned again.
    store.modify(id: copy.id) { $0.location = "Clinic" }
    try run()
    #expect(store.events["corp"]?.count == 1 && store.events["corp"]?.first?.location == nil)
    // What a draft can carry at all. A new field has to be thought about here.
    let draft = EventDraft(title: "", start: start, end: start, isAllDay: false)
    #expect(Mirror(reflecting: draft).children.compactMap(\.label) == ["title", "start", "end", "isAllDay", "location", "notes", "url", "isBusy"])
}

/// More than 25 at once only with a click, and only as many as were on the screen.
@Test func manyChangesNeedAnAnswer() throws {
    let store = InMemoryStore(), engine = SyncEngine(store: store)
    func add(_ index: Int) {
        let start = RandomCalendars.now.addingTimeInterval(Double(index + 1) * 3600)
        store.add(CalendarEvent(id: "p\(index)", key: "p\(index)", title: "A", start: start, end: start.addingTimeInterval(900)), to: "personal")
    }
    func run(dryRun: Bool = false, allowed: SyncReport = SyncReport(), settings: SyncSettings = SyncSettings()) throws -> SyncReport {
        try engine.run(personalID: "personal", corpID: "corp", settings: settings, now: RandomCalendars.now, dryRun: dryRun, allowed: allowed).total
    }
    for index in 0..<26 { add(index) }
    let plan = SyncReport(added: 26)
    #expect(try run(dryRun: true) == plan)
    #expect(throws: SyncError.tooMuch(plan)) { try run() }
    add(26)
    #expect(throws: SyncError.tooMuch(SyncReport(added: 27))) { try run(allowed: plan) }
    #expect(store.log.isEmpty)
    #expect(try run(allowed: SyncReport(added: 27)).added == 27)

    var renamed = SyncSettings()
    renamed.blockTitle = "Taken"
    #expect(throws: SyncError.tooMuch(SyncReport(changed: 27))) { try run(settings: renamed) }
    store.remove(id: "p0")
    store.remove(id: "p1")
    #expect(try run().removed == 2)
    // Exactly 25 are still usual.
    #expect(try run(settings: renamed).changed == 25)
    #expect(throws: SyncError.tooMuch(SyncReport(removed: 25))) {
        try engine.removeAllMirrors(personalID: "personal", corpID: "corp", settings: renamed, now: RandomCalendars.now, limit: 24)
    }
    #expect(try engine.countMirrors(personalID: "personal", corpID: "corp", settings: renamed, now: RandomCalendars.now) == 25)
}
