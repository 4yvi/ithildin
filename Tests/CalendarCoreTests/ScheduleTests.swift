import Foundation
import Testing
@testable import CalendarCore

private func event(_ id: String, _ start: Int, _ end: Int) -> DayEvent {
    DayEvent(id: id, title: id, start: start, end: end, source: .work)
}

private let events = [event("b", 795, 825), event("a", 750, 810), event("c", 900, 945)]

@Test func knowsWhatRunsAndWhatComes() {
    let before = DaySchedule(events: events, now: 738)
    #expect(before.events.map(\.id) == ["a", "b", "c"])
    #expect(before.current == nil && before.next?.id == "a")

    let both = DaySchedule(events: events, now: 800, preferred: "b")
    #expect(both.current?.id == "b" && both.another?.id == "a" && both.next?.id == "c")
    #expect(DaySchedule(events: events, now: 800).current?.id == "a")
    #expect(both.phase(of: events[2]) == .ahead)
    #expect(abs(both.progress(of: events[1]) - 50.0 / 60) < 1e-9)

    // A meeting is over at the very minute it ends.
    #expect(DaySchedule(events: events, now: 825).running.isEmpty)
    #expect(DaySchedule(events: events, now: 1000).next == nil)
}

@Test func findsOverlaps() {
    let day = DaySchedule(events: events, now: 738)
    #expect(day.overlap(of: events[1])?.event.id == "b" && day.overlap(of: events[1])?.minutes == 15)
    #expect(day.overlap(of: events[0])?.event.id == "a")
    #expect(day.overlap(of: events[2]) == nil)
    // One right after another is not an overlap.
    #expect(DaySchedule(events: [event("a", 600, 660), event("b", 660, 700)], now: nil).overlap(of: event("a", 600, 660)) == nil)
}

@Test func cutsEventsToTheDay() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "Europe/Amsterdam"))
    func date(_ day: Int, _ hour: Int, _ minute: Int = 0) throws -> Date {
        try #require(calendar.date(from: DateComponents(year: 2030, month: 5, day: day, hour: hour, minute: minute)))
    }
    func cut(_ from: Date, _ to: Date) throws -> DayEvent? {
        DayEvent(id: "x", title: "x", from: from, to: to, on: try date(6, 12), calendar: calendar, source: .work)
    }
    let usual = try cut(try date(6, 10, 15), try date(6, 11)), night = try cut(try date(5, 23), try date(6, 1))
    #expect(usual?.start == 615 && usual?.end == 660)
    #expect(night?.start == 0 && night?.end == 60)
    #expect(try cut(try date(6, 22), try date(7, 0))?.end == 1440)
    #expect(try cut(try date(5, 10), try date(6, 0)) == nil)
    #expect(try cut(try date(7, 0), try date(7, 1)) == nil)

    #expect(DayTime(try date(6, 12, 30), calendar: calendar) == DayTime(minute: 750))
    #expect(DayTime(minute: 749, second: 20).seconds(until: 750) == 40)
    // 2030-05-06 is a Monday, 05-10 a Friday.
    #expect(DayTabs.offsets(today: try date(6, 9), calendar: calendar) == [0, 1, 2])
    #expect(DayTabs.offsets(today: try date(10, 9), calendar: calendar) == [0, 1, 3])
}

@Test func findsTheLinkOfACall() {
    func find(url: String? = nil, location: String? = nil, notes: String? = nil) -> MeetingLink? {
        MeetingLink.find(url: url, location: location, notes: notes)
    }
    #expect(find(url: "https://us02web.zoom.us/j/123?pwd=abc")?.service == .zoom)
    #expect(find(location: "Room 5, https://meet.google.com/abc-defg-hij")?.text == "meet.google.com/abc-defg-hij")
    #expect(find(notes: "Join: <https://teams.microsoft.com/l/meetup-join/19%3ameeting/0> or call")?.service == .teams)
    // A known service in the notes wins over an unknown address.
    #expect(find(url: "https://wiki.example/page", notes: "https://zoom.us/j/5")?.service == .zoom)
    #expect(find(url: "https://calls.example/room")?.service == .other)
    #expect(find(location: "Gym on Fifth", notes: "see https://wiki.example/page") == nil)
    #expect(find(notes: "https://telemost.yandex.ru/j/123")?.service == .telemost)
    #expect(find(location: "https://telemost.yandex.ru/")?.text == "telemost.yandex.ru/")
    // A server of one's own, and a place that the calendar has cut short.
    #expect(find(location: "https://meet.example/room/abc", notes: "https://wiki.example <https://meet.example/room/abcdef>")?.text
        == "meet.example/room/abcdef")
    // Lookalikes and pages that are not calls.
    #expect(find(notes: "https://zoom.us.evil.example/j/1 https://notzoom.us/j/1 https://support.zoom.us/hc/en") == nil)
    #expect(find(url: "ftp://zoom.us/j/1") == nil)
}

@Test(arguments: [
    ("https://zoom.us/j/5", true), ("https://calls.example/maps", true), ("https://maps.apple.com/?q=cafe", false),
    ("https://www.google.com/maps/place/cafe", false), ("https://yandex.ru/maps/-/abc", false), ("https://2gis.ru/firm/1", false),
    ("https://maps.apple/p/x", false), ("https://maps.yandex.ru/?text=cafe", false), ("https://www.waze.com/ul/x", false), ("https://openstreetmap.org/node/1", false)
])
func aMapIsNotACall(address: String, isCall: Bool) throws {
    #expect(MeetingLink(url: try #require(URL(string: address)), service: .other).isCall == isCall)
}

/// In Amsterdam the clocks go from 3:00 back to 2:00 on 2030-10-27, and from 2:00 on to 3:00 on 2030-03-31.
@Test func countsMeetingsOnTheDaysTheClocksChange() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "Europe/Amsterdam"))
    var utc = calendar
    utc.timeZone = try #require(TimeZone(identifier: "UTC"))
    func cut(_ month: Int, _ day: Int, _ from: (Int, Int), _ to: (Int, Int)) throws -> DayEvent? {
        func date(_ time: (Int, Int)) throws -> Date {
            try #require(utc.date(from: DateComponents(year: 2030, month: month, day: day, hour: time.0, minute: time.1)))
        }
        return DayEvent(id: "x", title: "x", from: try date(from), to: try date(to), on: try date((12, 0)), calendar: calendar, source: .work)
    }
    // From 2:30 to 2:30 an hour later.
    let back = try #require(try cut(10, 27, (0, 30), (1, 30)))
    #expect(back.start == 150 && back.end == 210)
    // From 2:45 to 2:15.
    let short = try #require(try cut(10, 27, (0, 45), (1, 15)))
    #expect(short.start == 165 && short.end == 195)
    // From 2:10 to 2:40 an hour later: the clock shows half an hour.
    let long = try #require(try cut(10, 27, (0, 10), (1, 40)))
    #expect(long.start == 130 && long.end - long.start == 90)
    // From 1:30, before that hour, into its second pass.
    let into = try #require(try cut(10, 27, (23 - 24, 30), (1, 15)))
    #expect(into.start == 90 && into.end - into.start == 105)
    // Over the whole of it, and only within its second pass: the clock is right.
    #expect(try cut(10, 27, (0, 10), (3, 0))?.end == 240 && cut(10, 27, (1, 10), (1, 40))?.end == 160)
    // An end before the beginning, also when the clock shows it the other way round.
    #expect(try cut(10, 27, (1, 10), (0, 40)).map { $0.end - $0.start } == 0 && cut(6, 1, (10, 0), (9, 0)).map { $0.end - $0.start } == 0)
    // From 1:30 to 3:30, though it takes an hour.
    let on = try #require(try cut(3, 31, (0, 30), (1, 30)))
    #expect(on.start == 90 && on.end == 210)
}

@Test func aMeetingWithoutALengthIsOnForAMinute() {
    let moment = event("m", 600, 600)
    #expect(DaySchedule(events: [moment], now: 599).phase(of: moment) == .ahead)
    #expect(DaySchedule(events: [moment], now: 600).current == moment)
    #expect(DaySchedule(events: [moment], now: 601).phase(of: moment) == .past)
}
