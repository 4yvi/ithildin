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

/// The same at the same time: only a twin in which nothing has been changed is deleted.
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
    // Only a click takes them, and only what was on the screen, as it was there.
    let shown = try desk.pass(dryRun: true).left
    #expect(Set(shown.map(\.title)) == ["Call Ann instead", "Busy"] && shown.allSatisfy { $0.reason == .changed && $0.isRemovable })
    desk.store.modify(id: "mine") { $0.title = "Call Ann and Bob" }
    desk.duplicate("noted", as: "later", in: "corp") { $0.location = "Room 6" }
    #expect(try desk.remove(shown) == 1 && desk.copies.map(\.id).sorted() == ["later", "mine", "mirror-1", "mirror-2"])
    #expect(try desk.remove(desk.pass(dryRun: true).left) == 2 && desk.copies.count == 2 && desk.run() == SyncReport())
}

/// Copies left by CalMirror whose events were gone before we came.
@Test func strangersAreOnlyCounted() throws {
    let desk = Desk()
    desk.add("p1", hours: 7)
    desk.add("old", to: "corp", hours: 9) { ($0.title, $0.notes) = ("Busy", "[calmirror:p2c:0123456789abcdef]") }
    #expect(try desk.run(dryRun: true) == SyncReport(added: 1, strays: 1))
    for _ in 0..<3 { try desk.run() }
    #expect(desk.all("corp").contains { $0.id == "old" })
    let left = try desk.pass().left
    #expect(left.map(\.reason) == [.noOriginal] && left.map(\.id) == ["old"])
    #expect(try desk.remove(left) == 1 && desk.run() == SyncReport())
}

/// A lost journal deletes nothing by itself, whatever has happened meanwhile.
@Test func withoutAJournalNothingIsDeleted() throws {
    for number in 0..<60 {
        var calendars = RandomCalendars(number)
        let desk = Desk(calendars.store)
        desk.settings = calendars.settings
        try desk.agree()
        calendars.live()
        desk.journal = Journal()
        #expect(try desk.agree().total.removed == 0)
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
        // The changed one stays the copy of the event, there will not be another.
        #expect(try desk.run() == SyncReport(strays: 1) && desk.run() == SyncReport(strays: 1))
        desk.store.remove(id: "c1")
        desk.store.remove(id: "c2")
        try desk.run()
        #expect(desk.all("personal").map(\.title) == ["Mine"])
        // Not even a click takes it.
        let left = try desk.pass().left
        #expect(left.count == 1 && !left[0].isRemovable)
        #expect(try desk.remove(left) == 0 && desk.removeAll() == 0 && desk.mirrors().others == 1)
    }
}

@Test func everyWriteLooksOnceMore() throws {
    let desk = Desk(), mark = "[calmirror:c2p:8d453cea4d1e2e6d]"
    let copy = desk.event("m", hours: 5) { $0.notes = "agenda\n\n" + mark }
    let expected = MirrorReference(direction: .corpToPersonal, hash: "8d453cea4d1e2e6d", calendarID: "personal", start: copy.start, content: Fingerprint(copy))
    func refusal(in calendar: String? = "personal", _ edit: (inout CalendarEvent) -> Void = { _ in }) -> NotOurs.Reason? {
        var event = copy
        edit(&event)
        do { try MirrorCheck.check(event, in: calendar, is: expected) } catch { return (error as? NotOurs)?.reason }
        return nil
    }
    #expect(refusal() == nil && refusal { ($0.notes, $0.attendees) = ("agenda\r\n " + mark, 0) } == nil && refusal { $0.title = "Other" } == .otherContent)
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

/// Nothing is made twice, whatever is pressed, and there is a way on.
@Test(arguments: [false, true])
func aServerWithoutMarksAsks(isLate: Bool) throws {
    let desk = Desk()
    desk.store.stripsMarks = !isLate
    desk.add("p1", hours: 5)
    desk.add("c1", to: "corp", hours: 7)
    try desk.run()
    if isLate {
        // We have read them back before the server has had its turn, and it gives them other names too.
        try desk.run()
        for copy in desk.copies { desk.store.modify(id: copy.id) { ($0.notes, $0.id) = (nil, $0.id + "-server") } }
    }
    for _ in 0..<3 { #expect(throws: Asked.tooMuch(SyncReport(), because: .marksLost(2))) { try desk.run() } }
    try desk.agree()
    for _ in 0..<3 { #expect(try desk.run().isEmpty) }
    #expect(desk.all("corp").count == 2 && desk.all("personal").count == 2)
    // One more event, one more question. The others are settled.
    desk.store.stripsMarks = true
    desk.add("p2", hours: 9)
    #expect(try desk.run().added == 1)
    #expect(throws: Asked.tooMuch(SyncReport(), because: .marksLost(1))) { try desk.run() }
}

/// A copy of a work meeting without its mark is not a personal event, whatever has become of the meeting. An own event at the
/// same time is one.
@Test(arguments: [true, false])
func copiesWithoutMarksAreNotCopiedBack(isOn: Bool) throws {
    let desk = Desk()
    desk.add("c1", to: "corp", hours: 5) { $0.notes = "agenda" }
    try desk.run()
    try desk.run()
    // The server has made two of it, one of them without any notes, and both have other names.
    desk.store.modify(id: "mirror-1") { ($0.id, $0.key, $0.notes) = ("s1", "s1", "agenda") }
    desk.duplicate("s1", as: "s2", in: "personal") { ($0.key, $0.notes) = ("s2", nil) }
    desk.settings.corpToPersonal = isOn
    if isOn { desk.store.modify(id: "c1") { $0.isDeclined = true } }
    #expect(try desk.run().isEmpty)
    desk.add("own", hours: 5)
    #expect(try desk.run() == SyncReport(added: 1))
}

/// Let go, renamed by the server, and then the meeting gets another title. And one day the calendar is read by half.
@Test func whatWasLetGoStaysKnown() throws {
    let desk = Desk()
    desk.add("c1", to: "corp", hours: 5)
    try desk.run()
    desk.store.modify(id: "mirror-1") { $0.notes = nil }
    try desk.agree()
    desk.store.modify(id: "mirror-1") { $0.id = "server" }
    #expect(try desk.run().isEmpty)
    desk.store.modify(id: "c1") { $0.title = "Plan" }
    desk.store.modify(id: "server") { $0.title = "Mine" }
    #expect(try desk.run().isEmpty)
    desk.store.hides = { $0.id == "server" }
    #expect(try desk.run() == SyncReport(added: 1))
    // It is there after all: ours goes, and there is no question.
    desk.store.hides = { _ in false }
    #expect(try desk.run() == SyncReport(removed: 1) && desk.run().isEmpty && desk.all("personal").map(\.title) == ["Mine"])
}

/// A copy that was let go and then carried to another time is an event of its owner, and work sees that the time is taken.
@Test func whatWasLetGoMayBecomeAnOwnEvent() throws {
    let desk = Desk()
    desk.add("c1", to: "corp", hours: 5)
    try desk.run()
    desk.store.modify(id: "mirror-1") { $0.notes = nil }
    try desk.agree()
    desk.store.modify(id: "mirror-1") {
        $0.title = "Dinner"
        $0.move(hours: 24)
    }
    // The block for the dinner, and a new copy of the meeting.
    #expect(try desk.run() == SyncReport(added: 2) && desk.all("corp").filter(\.isMirror).count == 1)
}

/// The copy that was let go is gone, there is a new one, and an own event with the same title beside it.
@Test func anOwnEventDoesNotReplaceTheCopy() throws {
    let desk = Desk()
    desk.add("c1", to: "corp", hours: 5)
    try desk.run()
    desk.store.modify(id: "mirror-1") { $0.notes = nil }
    try desk.agree()
    desk.store.remove(id: "mirror-1")
    try desk.run()
    desk.add("own", hours: 5) { ($0.title, $0.notes) = ("Event c1", "Bring the plan") }
    #expect(try desk.run() == SyncReport(added: 1) && desk.all("personal").filter(\.isMirror).count == 1)
}

/// Leaving the copies without marks is no answer to the loss of most of a calendar.
@Test func everyQuestionIsAskedApart() throws {
    let desk = Desk()
    for index in 0..<9 { desk.add("c\(index)", to: "corp", hours: Double(index + 5)) }
    try desk.run()
    let last = try #require(desk.copies.first { $0.title == "Event c8" }).id
    desk.store.modify(id: last) { $0.notes = nil }
    for index in 0..<8 { desk.store.remove(id: "c\(index)") }
    let plan = try desk.pass(dryRun: true).plan
    #expect(throws: Asked.tooMuch(SyncReport(removed: 8), because: .marksLost(1))) { try desk.run() }
    #expect(throws: Asked.tooMuch(SyncReport(removed: 8), because: .sourcesGone)) { try desk.pass(consent: .init(plan, to: [.marksLost(1)])) }
    #expect(try desk.pass(consent: .init(plan, to: [.marksLost(1), .sourcesGone])).changes == 8)
}

/// Only the link of the meeting has changed. A server that drops links is not written to again and again.
@Test func aNewLinkIsCopied() throws {
    let desk = Desk(), new = URL(string: "https://calls.example/6")
    desk.add("c1", to: "corp", hours: 5) { $0.url = URL(string: "https://calls.example/5") }
    try desk.run()
    desk.store.modify(id: "c1") { $0.url = new }
    #expect(try desk.run() == SyncReport(changed: 1) && desk.all("personal").first?.url == new)
    desk.store.modify(id: "mirror-1") { $0.url = nil }
    #expect(try desk.run().isEmpty && desk.run().isEmpty)
}

/// The numbers of the first version are those of a journal that has been written by it.
@Test func fingerprintsKeepTheirVersion() throws {
    let desk = Desk(), mark = "[calmirror:c2p:0123456789abcdef]"
    let plain = desk.event("a", hours: 5) { $0.notes = "Ann's “A”" + mark }
    let html = desk.event("a", hours: 5) { $0.notes = "Ann&apos;s &#8220;A&#x201d;" + mark }
    #expect(Fingerprint(plain).isKept(in: html) && !Fingerprint(plain, version: nil).isKept(in: html))
    let old = try JSONDecoder().decode(Fingerprint.self, from: JSONEncoder().encode(Fingerprint(html, version: nil)))
    #expect(old != Fingerprint(html) && old.isKept(in: html))
}

/// The owner empties the notes of a copy, agrees, and deletes one or the other: the sync never stops for good.
@Test func emptiedNotesDoNotStopTheSync() throws {
    let desk = Desk()
    desk.add("c1", to: "corp", hours: 5)
    try desk.run()
    try desk.run()
    desk.store.modify(id: "mirror-1") { $0.notes = nil }
    #expect(throws: Asked.tooMuch(SyncReport(), because: .marksLost(1))) { try desk.run() }
    try desk.agree()
    #expect(try desk.run().isEmpty && desk.all("personal").map(\.id) == ["mirror-1"])
    // Another event and a change of this one do not bring the question back.
    desk.add("c2", to: "corp", hours: 6)
    #expect(try desk.run().added == 1)
    desk.store.modify(id: "c1") { $0.title = "Plan" }
    #expect(try desk.run().isEmpty)
    // Deleted at last, it comes back with a mark, and so on.
    desk.store.remove(id: "mirror-1")
    #expect(try desk.run().added == 1 && desk.run().isEmpty)
    desk.store.remove(id: "mirror-3")
    #expect(try desk.run().added == 1 && desk.run().isEmpty)
}

@Test func copiesThatVanishAtOnceAreAskedAbout() throws {
    let desk = Desk()
    desk.add("p1", hours: 5)
    desk.add("p2", hours: 5)
    try desk.run()
    desk.store.remove(id: "mirror-1")
    #expect(throws: Asked.tooMuch(SyncReport(added: 1), because: .copiesGone)) { try desk.run() }
    #expect(try desk.agree().changes == 1 && desk.run().isEmpty)
    // Later the calendar is known to keep them, and a deleted copy just comes back.
    desk.store.remove(id: "mirror-2")
    #expect(try desk.run().added == 1)
}

// MARK: - Copies changed where they are

/// The owner rewrites the copy itself. The meeting may change or be cancelled, the copy stays and there is no second one.
@Test func aCopyChangedInPlaceBelongsToTheOwner() throws {
    let desk = Desk()
    desk.add("c1", to: "corp", hours: 5) { $0.notes = "agenda" }
    desk.add("p1", hours: 7)
    try desk.run()
    desk.store.modify(id: "mirror-2") { $0.title = "Dinner with Ann" }
    desk.store.modify(id: "mirror-1") { $0.notes = "Do not book me here " + ($0.notes ?? "") }
    let own = desk.copies
    #expect(own.count == 2)
    func isAsItWas() -> Bool { desk.copies == own }
    // Before the first look at it, after it, and with changed events.
    #expect(try desk.run() == SyncReport(strays: 2) && desk.run() == SyncReport(strays: 2) && isAsItWas())
    desk.store.modify(id: "c1") { ($0.title, $0.location) = ("Plan", "Room 5") }
    desk.store.modify(id: "p1") { $0.end.addTimeInterval(1800) }
    #expect(try desk.run() == SyncReport(strays: 2) && isAsItWas())
    desk.store.remove(id: "c1")
    desk.store.remove(id: "p1")
    let left = try desk.pass().left
    #expect(left.map(\.reason) == [.changed, .changed] && Set(left.map(\.title)) == ["Dinner with Ann", "Busy"] && isAsItWas())
    #expect(try desk.removeAll() == 0 && desk.mirrors().others == 2)
}

/// Carried away, rewritten and brought back. Meanwhile there is a new copy.
@Test func aCopyThatComesBackChangedStays() throws {
    let desk = Desk()
    desk.add("c1", to: "corp", hours: 5)
    try desk.run()
    try desk.run()
    desk.store.modify(id: "mirror-1") { $0.move(hours: 24) }
    #expect(try desk.run() == SyncReport(added: 1))
    desk.store.modify(id: "mirror-1") {
        $0.title = "Dinner"
        $0.move(hours: -24)
    }
    #expect(try desk.run() == SyncReport(strays: 1))
    desk.store.modify(id: "c1") { $0.title = "Plan" }
    #expect(try desk.run() == SyncReport(changed: 1, strays: 1))
    desk.store.remove(id: "c1")
    #expect(try desk.run() == SyncReport(removed: 1, strays: 1) && desk.copies.map(\.title) == ["Dinner"])
}

/// A fresh copy is made of what the owner has thrown away.
@Test func aRemovedChangeMakesRoomForACopy() throws {
    let desk = Desk()
    desk.add("c1", to: "corp", hours: 5)
    try desk.run()
    desk.store.modify(id: "mirror-1") { $0.title = "Dinner" }
    #expect(try desk.remove(desk.pass().left) == 1)
    #expect(try desk.run() == SyncReport(added: 1) && desk.copies.map(\.title) == ["Event c1"])
}

/// What servers do to a copy is not a change: line endings, HTML, a link that is dropped.
@Test func serversMayRewriteCopies() throws {
    let desk = Desk()
    desk.add("c1", to: "corp", hours: 5) { ($0.notes, $0.url) = ("Q&A <soon>\nBring \"x\"", URL(string: "https://calls.example/5")) }
    try desk.run()
    desk.store.modify(id: "mirror-1") {
        let mark = $0.notes?.split(separator: "\n").last ?? ""
        ($0.notes, $0.url) = ("<html><body><p>Q&amp;A &lt;soon&gt;<br/>\r\nBring &quot;x&quot;</p><div class=\"a\">\(mark)</div></body></html>", nil)
    }
    #expect(try desk.run() == SyncReport() && desk.run() == SyncReport())
    desk.store.modify(id: "c1") { $0.title = "Plan" }
    #expect(try desk.run() == SyncReport(changed: 1) && desk.run() == SyncReport())
    // A tick, a word or a link of the owner is.
    for change in [{ (event: inout CalendarEvent) in event.title += " ✅" }, { $0.notes = "x" + ($0.notes ?? "") }, { $0.url = URL(string: "https://my.example") }] {
        let other = Desk()
        other.add("c1", to: "corp", hours: 5) { $0.notes = "agenda" }
        try other.run()
        other.store.modify(id: "mirror-1", change)
        #expect(try other.run() == SyncReport(strays: 1))
    }
}

/// Copies of CalMirror have no fingerprint: right ones are taken over, others are asked about.
@Test func copiesOfCalMirrorAreTakenOverWhenTheyAreRight() throws {
    let desk = Desk()
    desk.add("c1", to: "corp", hours: 5)
    desk.add("c2", to: "corp", hours: 6)
    try desk.run()
    desk.journal = Journal()
    desk.store.modify(id: "c2") { $0.title = "Plan" }
    #expect(try desk.run() == SyncReport(strays: 1))
    desk.store.modify(id: "c1") { $0.title = "Lunch" }
    #expect(try desk.run() == SyncReport(changed: 1, strays: 1))
    #expect(desk.all("personal").map(\.title) == ["Lunch", "Event c2"])
}

/// A journal of the version before, without fingerprints.
@Test func anOldJournalIsRead() throws {
    let desk = Desk()
    desk.add("c1", to: "corp", hours: 5)
    desk.add("c2", to: "corp", hours: 6)
    try desk.run()
    try desk.run()
    var box = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(desk.journal)) as? [String: [String: [String: Any]]])
    for (name, entry) in box["entries"] ?? [:] { box["entries"]?[name] = entry.filter { !["written", "kept", "source", "isLetGo"].contains($0.key) } }
    let old = try JSONDecoder().decode(Journal.self, from: JSONSerialization.data(withJSONObject: box))
    #expect(!old.isEmpty && old != desk.journal)
    desk.journal = old
    desk.store.remove(id: "c2")
    // Nothing proves what is in the orphan. The other one is right, so it is known from now on.
    #expect(try desk.run() == SyncReport(strays: 1))
    desk.store.remove(id: "c1")
    #expect(try desk.run() == SyncReport(removed: 1, strays: 1))
}

/// The button for all of them takes only what is ours, and says how many stay.
@Test func removingAllLeavesWhatHasBeenChanged() throws {
    let desk = Desk()
    for index in 0..<4 { desk.add("c\(index)", to: "corp", hours: Double(index + 5)) }
    desk.add("old", to: "corp", hours: 30) { ($0.title, $0.notes) = ("Busy", "[calmirror:p2c:0123456789abcdef]") }
    try desk.run()
    desk.store.modify(id: "mirror-1") { $0.title = "Dinner" }
    desk.store.modify(id: "mirror-2") { $0.move(hours: 48) }
    // The other direction may be switched off meanwhile.
    desk.settings.corpToPersonal = false
    let shown = try desk.mirrors()
    #expect(Set(shown.ours.map(\.id)) == ["mirror-3", "mirror-4"] && shown.others == 3)
    desk.store.modify(id: "mirror-3") { $0.location = "Home" }
    #expect(try desk.remove(shown.ours) == 1 && desk.copies.count == 4)
}

/// After the takeover nothing is done but what was shown.
@Test func theFirstPassDoesOnlyWhatWasShown() throws {
    let desk = Desk()
    desk.add("c1", to: "corp", hours: 5)
    let seen = try desk.pass(dryRun: true).plan
    desk.add("c2", to: "corp", hours: 6)
    #expect(throws: Asked.tooMuch(SyncReport(added: 2), because: .notShown)) { try desk.pass(consent: .init(seen, to: [.large, .notShown], isOnlyThis: true)) }
    #expect(throws: Asked.tooMuch(SyncReport(added: 2), because: .notShown)) { try desk.pass(consent: .init(isOnlyThis: true)) }
    #expect(desk.store.log.isEmpty)
    let again = try desk.pass(dryRun: true).plan
    #expect(try desk.pass(consent: .init(again, to: [.large, .notShown], isOnlyThis: true)).changes == 2)
    // Nothing to do is no question.
    #expect(try desk.pass(consent: .init(isOnlyThis: true)).changes == 0)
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
    // Renamed and orphaned between two runs: what is in them is still what we wrote.
    desk.store.rename()
    desk.store.remove(id: "c1''")
    desk.store.remove(id: "p1''")
    #expect(try desk.run() == SyncReport(removed: 2))
}

/// Events that last all day begin at another moment after a journey.
@Test func daysAreComparedAsDays() {
    let desk = Desk(), start = Calendar.current.startOfDay(for: RandomCalendars.now)
    let event = desk.event("m", hours: 0) { ($0.start, $0.isAllDay) = (start, true) }
    var journal = Journal()
    for (hash, hours) in [("a", -7.0), ("b", 7.0)] {
        let copy = MirrorReference(
            direction: .corpToPersonal, hash: hash, calendarID: "personal", start: start.addingTimeInterval(hours * 3600), content: Fingerprint(event)
        )
        journal.write(Journal.Note(reference: copy, id: "m", isAllDay: true, wasSeen: true))
    }
    #expect(journal.entry(.corpToPersonal, "b", in: "personal")?.isAtStart(of: event) == true)
    #expect(journal.entry(.corpToPersonal, "a", in: "personal")?.isAtStart(of: event) == false)
    #expect(journal.entry(.corpToPersonal, "b", in: "other") == nil && journal.entry(.personalToCorp, "b", in: "personal") == nil)
}

// MARK: - Lost events

@Test func anEmptyCalendarAsks() throws {
    for count in [3, 8] {
        let desk = Desk()
        for index in 0..<count { desk.add("c\(index)", to: "corp", hours: Double(index + 5)) }
        // What is over is not a loss.
        for index in 0..<9 { desk.add("c-old\(index)", to: "corp", hours: Double(-index - 5)) }
        desk.add("p", hours: 2)
        try desk.run()
        desk.store.hides = { $0.id.hasPrefix("c") }
        let lost = SyncReport(removed: count + 9)
        if count == 8 {
            #expect(throws: Asked.tooMuch(lost, because: .sourcesGone)) { try desk.run() }
            #expect(desk.copies.count == count + 10)
            // It was only being loaded.
            desk.store.hides = { _ in false }
            #expect(try desk.run().isEmpty)
            desk.store.hides = { $0.id.hasPrefix("c") }
        }
        #expect(try desk.run(count == 8 ? lost : nil) == lost && desk.run().isEmpty)
    }
}

/// A series that begins an hour later is not lost. One that has mostly been declined is.
@Test func aMovedSeriesIsNotALoss() throws {
    for isMoved in [true, false] {
        let desk = Desk()
        func week(_ hour: Double, _ count: Int) {
            for day in 0..<count {
                let one = desk.event("series", hours: Double(day * 24) + hour)
                desk.store.add(one, to: "corp")
            }
        }
        week(5, isMoved ? 30 : 10)
        try desk.agree()
        desk.store.remove(id: "series")
        if isMoved {
            week(6, 30)
            #expect(try desk.run() == SyncReport(added: 30, removed: 30))
        } else {
            week(5, 2)
            #expect(throws: Asked.tooMuch(SyncReport(removed: 8), because: .sourcesGone)) { try desk.run() }
        }
    }
}

@Test func losingMostOfACalendarAsks() throws {
    for (count, lost, asks) in [(11, 6, true), (12, 6, false), (8, 5, false), (30, 14, false), (30, 16, true)] {
        let desk = Desk()
        for index in 0..<count { desk.add("c\(index)", to: "corp", hours: Double(index + 5)) }
        try desk.agree()
        for index in 0..<lost { desk.store.remove(id: "c\(index)") }
        let plan = SyncReport(removed: lost)
        if asks { #expect(throws: Asked.tooMuch(plan, because: .sourcesGone)) { try desk.run() } }
        #expect(try desk.run(asks ? plan : nil) == plan, "\(count) \(lost)")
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
    try desk.agree()
    for step in 0..<(5 * 7 * 2) {
        desk.now = RandomCalendars.now.addingTimeInterval(Double(step) * 12 * 3600)
        if !keepsPast { for event in desk.all("corp") where event.end < desk.now && !event.isMirror && event.id != "c32-1" { desk.store.remove(id: event.id) } }
        if step == 20 { desk.settings.corpToPersonal = false }
        if step == 24 { desk.settings.corpToPersonal = true }
        #expect(throws: Never.self) { try desk.run() }
    }
}

// MARK: - Everything together

/// Something an owner does to an event.
private func change(_ event: inout CalendarEvent, _ kind: Int, _ settings: SyncSettings) {
    switch kind {
    case 0: event.move(hours: event.isAllDay ? 24 : 1)
    case 1: event.attendees = 2
    case 2: event.isRecurring = true
    case 3: event.title = "Made of a copy"
    case 4: event.location = "Somewhere"
    case 5: event.notes = "Remember this. " + (event.notes ?? "")
    case 6: event.url = URL(string: "https://my.example")
    // Without that rule the source itself may have become free, then the copy is just right.
    case 7 where settings.skipFree: event.isBusy = false
    default: event.end.addTimeInterval(event.isAllDay ? 86400 * 9 : 600)
    }
}

/// The owner changes copies where they are and makes other things of them, the journal is lost, events come and go: no pass
/// ever writes to anything the owner has touched.
@Test func theEventsOfTheOwnerNeverChange() throws {
    var kept = 0
    for number in 0..<40 {
        var calendars = RandomCalendars(number), own: [String: (calendar: String, event: CalendarEvent)] = [:]
        let store = calendars.store, desk = Desk(store)
        desk.settings = calendars.settings
        for round in 0..<6 {
            for calendar in ["personal", "corp"] {
                for (index, event) in desk.all(calendar).enumerated() where event.isMirror && own[event.id] == nil && (index + number) % 4 == 0 {
                    var mine = event
                    change(&mine, (number + round + index / 4) % 9, desk.settings)
                    // Every other time it is a copy of the copy.
                    if index % 2 == 0 { mine.id = "own-\(round)-\(calendar)-\(index)" } else { store.remove(id: event.id) }
                    own[mine.id] = (calendar, mine)
                    store.add(mine, to: calendar)
                }
            }
            if round == 3 { desk.journal = Journal() }
            try desk.agree()
            for (id, item) in own { #expect(desk.all(item.calendar).first { $0.id == id } == item.event, "\(number) \(round) \(id)") }
            #expect(try desk.mirrors().ours.allSatisfy { own[$0.id] == nil })
            kept = max(kept, own.count)
            calendars.live()
            // That was not the owner.
            for (id, item) in own {
                store.remove(id: id)
                store.add(item.event, to: item.calendar)
            }
        }
    }
    #expect(kept > 5)
}
