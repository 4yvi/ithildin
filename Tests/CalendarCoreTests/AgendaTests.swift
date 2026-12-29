import Foundation
import Testing
@testable import CalendarCore

private func amsterdam() throws -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "Europe/Amsterdam"))
    return calendar
}

private func utc(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0, _ second: Int = 0) throws -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return try #require(calendar.date(from: DateComponents(year: 2030, month: month, day: day, hour: hour, minute: minute, second: second)))
}

private func meeting(_ id: String, _ start: Date, minutes: Double = 30) -> Meeting {
    Meeting(id: id, title: id, start: start, end: start.addingTimeInterval(minutes * 60), source: .work)
}

@Test func theLastMinuteFollowsTheWarning() throws {
    let start = try utc(5, 6, 10), agenda = Agenda([meeting("a", start), meeting("b", try utc(5, 6, 10, 10))])
    func approach(_ before: Double, warn: Int = 15, last: Bool = true) -> Agenda.Approach? {
        agenda.approach(now: start.addingTimeInterval(-before), warnMinutes: warn, hasLastMinute: last)
    }
    let warned = Agenda.Approach.soon(since: start.addingTimeInterval(-900)), last = Agenda.Approach.lastMinute(since: start.addingTimeInterval(-60))
    #expect(approach(901) == nil && approach(900) == warned && approach(61) == warned && approach(60) == last && approach(1) == last)
    #expect(approach(60, last: false) == warned && approach(301, warn: 5) == nil && approach(1800, warn: 30) != nil)
    // The first has begun, the second is ten minutes away.
    #expect(approach(0) == .soon(since: start.addingTimeInterval(-300)))
}

/// Every moment something changes is one the clock is looked at, and there are no others.
@Test func looksAtTheClockOnlyWhenNeeded() throws {
    let calendar = try amsterdam(), start = try utc(5, 6, 10), agenda = Agenda([meeting("a", start), meeting("b", try utc(5, 7, 10))])
    var now = try utc(5, 6, 6), moments: [Date] = []
    while let next = agenda.nextMoment(after: now, warnMinutes: 15, hasLastMinute: true, calendar: calendar), moments.count < 8 {
        moments.append(next)
        now = next
    }
    #expect(moments == [
        try utc(5, 6, 9, 45), try utc(5, 6, 9, 59), start, try utc(5, 6, 10, 3), try utc(5, 6, 10, 30),
        // Midnight in Amsterdam, then the next day.
        try utc(5, 6, 22), try utc(5, 7, 9, 45), try utc(5, 7, 9, 59)
    ])
    #expect(try agenda.nextMoment(after: utc(5, 6, 9, 50), warnMinutes: 15, hasLastMinute: false, calendar: calendar) == start)
    #expect(try Agenda().nextMoment(after: now, warnMinutes: 15, hasLastMinute: true, calendar: calendar) == (utc(5, 7, 22)))
}

@Test func midnightAndTheClocksAreNothingSpecial() throws {
    let calendar = try amsterdam()
    // Five past midnight in Amsterdam, seen at 23:55.
    let night = Agenda([meeting("n", try utc(5, 6, 22, 5))])
    #expect(try night.approach(now: utc(5, 6, 21, 55), warnMinutes: 15, hasLastMinute: true) == .soon(since: utc(5, 6, 21, 50)))
    #expect(try night.events(on: utc(5, 6, 12), calendar: calendar).isEmpty)
    #expect(try night.events(on: utc(5, 7, 12), calendar: calendar).first?.start == 5)
    // 2030-03-31: 1:55 is five minutes before 3:00.
    let spring = Agenda([meeting("s", try utc(3, 31, 1))])
    #expect(try spring.approach(now: utc(3, 31, 0, 55), warnMinutes: 5, hasLastMinute: true) == .soon(since: utc(3, 31, 0, 55)))
    #expect(try spring.approach(now: utc(3, 31, 0, 59), warnMinutes: 5, hasLastMinute: true) == .lastMinute(since: utc(3, 31, 0, 59)))
    // 2030-10-27: at 2:50 the meeting at the second 2:10 is still to come.
    let autumn = Agenda([meeting("o", try utc(10, 27, 1, 10))])
    #expect(try autumn.approach(now: utc(10, 27, 0, 50), warnMinutes: 30, hasLastMinute: true) == .soon(since: utc(10, 27, 0, 40)))
    // That day has 25 hours.
    #expect(try Agenda().nextMoment(after: utc(10, 26, 22), warnMinutes: 5, hasLastMinute: true, calendar: calendar) == (utc(10, 27, 23)))
}

@Test func tellsAboutAnotherMeetingOnlyAtItsBeginning() throws {
    let first = try utc(5, 6, 10), second = try utc(5, 6, 10, 15), agenda = Agenda([meeting("a", first), meeting("b", second)])
    func begun(_ now: Date, since: Date, except id: String? = nil) -> String? { agenda.begun(after: since, now: now, except: id)?.id }
    #expect(begun(second, since: first) == "b" && begun(second.addingTimeInterval(59), since: first) == "b")
    #expect(begun(second.addingTimeInterval(60), since: first) == nil && begun(second.addingTimeInterval(-1), since: first) == nil)
    // The recording was started a little before its own meeting.
    #expect(begun(first, since: first.addingTimeInterval(-30), except: "a") == nil && begun(first, since: first.addingTimeInterval(-30)) == "a")
    #expect(try agenda.meeting(at: second)?.id == "b" && agenda.meeting(at: first)?.id == "a" && agenda.meeting(at: utc(5, 6, 9)) == nil)
}

@Test func aCallEnteredALittleEarlyBelongsToTheMeetingAhead() throws {
    let start = try utc(5, 6, 10), alone = Agenda([meeting("a", start)])
    func found(_ agenda: Agenda, _ before: Double) -> String? { agenda.meeting(at: start.addingTimeInterval(-before))?.id }
    #expect(found(alone, 38) == "a" && found(alone, 180) == "a" && found(alone, 181) == nil)
    // The one before is still on.
    let busy = Agenda([meeting("on", try utc(5, 6, 9, 30), minutes: 45), meeting("a", start)])
    #expect(found(busy, 120) == "a" && found(busy, 600) == "on")
}
