import Foundation
import Testing
@testable import CalendarCore

/// A meeting at minute 0. All times are minutes since then.
private struct Case: CustomTestStringConvertible {
    var name: String
    var now = 1.0
    /// Id, beginning and whether it has a link.
    var meetings: [(String, Double, Bool)] = [("a", 0, true)]
    var joined: Set<String> = []
    /// The calls and recordings that are on: since when and which meeting.
    var calls: [(Double, String?)] = []
    /// What is told about: "bright a", "calm a" or nothing.
    var expected: String

    var testDescription: String { name }
}

private let zero = Date(timeIntervalSince1970: 1_904_284_800)
private func at(_ minutes: Double) -> Date { zero.addingTimeInterval(minutes * 60) }

private func agenda(_ meetings: [(String, Double, Bool)]) -> Agenda {
    Agenda(meetings.map { id, start, hasLink in
        let link = hasLink ? URL(string: "https://meet.example/room").map { MeetingLink(url: $0, service: .other) } : nil
        return Meeting(id: id, title: id, start: at(start), end: at(start + 30), source: .work, link: link)
    })
}

@Test(arguments: [
    Case(name: "nobody has joined", expected: "bright a"),
    Case(name: "not yet", now: -0.1, expected: ""),
    Case(name: "the last second", now: 2.99, expected: "bright a"),
    Case(name: "three minutes are over, or the Mac has slept", now: 3, expected: ""),
    Case(name: "clicked", joined: ["a"], expected: ""),
    Case(name: "joined early, the call is on", calls: [(-5, nil)], expected: ""),
    Case(name: "joined early, into this very meeting", calls: [(-5, "a")], expected: ""),
    Case(name: "a call after the beginning", calls: [(0.5, "x")], expected: ""),
    Case(name: "an old call goes on", calls: [(-10.1, nil)], expected: "calm a"),
    Case(name: "another meeting is recorded", calls: [(-5, "x")], expected: "calm a"),
    Case(name: "an old recording, but a new call", calls: [(-40, "x"), (0.5, "x")], expected: ""),
    Case(name: "of two at once the one with a link", meetings: [("a", 0, false), ("b", 0, true)], expected: "bright b"),
    Case(name: "one of two at once is joined", meetings: [("a", 0, false), ("b", 0, true)], joined: ["a"], expected: ""),
    Case(name: "the newer one", now: 2.5, meetings: [("a", 0, true), ("b", 2, false)], joined: ["a"], expected: "bright b"),
    Case(name: "not back to the older one", now: 2.5, meetings: [("a", 0, true), ("b", 2, false)], joined: ["b"], expected: "")
])
private func aBeginningIsTold(_ item: Case) {
    let calls = item.calls.map { OngoingCall(since: at($0.0), eventID: $0.1) }
    let found = agenda(item.meetings).beginning(now: at(item.now), joined: item.joined, calls: calls)
    #expect(found.map { ($0.isCalm ? "calm " : "bright ") + $0.meeting.id } ?? "" == item.expected)
}

/// One address for the meeting of the morning and that of the afternoon.
@Test func aClickCountsOnlyAroundTheBeginning() {
    let day = agenda([("a", 0, true), ("b", 5, true), ("c", 240, true), ("d", 0, false)])
    func joined(_ now: Double) -> [String] { day.joinable(at: "https://meet.example/room", now: at(now)).map(\.id) }
    #expect(joined(-10.1).isEmpty && joined(-10) == ["a"] && joined(-1) == ["a", "b"] && joined(3) == ["b"] && joined(120).isEmpty)
    // Before the beginning a call that is on makes the last minute calm, and one that has ended does not.
    func isNextJoined(_ calls: [OngoingCall]) -> Bool { day.isNextJoined(now: at(-1), joined: [], calls: calls) }
    #expect(isNextJoined([OngoingCall(since: at(-5), eventID: nil)]) && !isNextJoined([]))
    #expect(!isNextJoined([OngoingCall(since: at(-60), eventID: nil)]) && !isNextJoined([OngoingCall(since: at(-5), eventID: "x")]))
}
