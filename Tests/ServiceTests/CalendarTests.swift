import CalendarCore
import Foundation
import IthildinKit
import SyncCore
import Testing
@testable import Ithildin
@testable import NotchCore

private final class Hands: Sendable {
    let time: Shared<Date>
    let clock: WallClock

    init(_ start: Date, zone: String = "Europe/Amsterdam") throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: zone))
        let time = Shared(start), fixed = calendar
        self.time = time
        clock = WallClock(now: { time.value }, calendar: { fixed })
    }
}

/// 2030-05-06 10:00 in Amsterdam, a Monday.
private let morning = Date(timeIntervalSince1970: 1_904_284_800)

@MainActor
private func service(_ store: SpyStore, _ hands: Hands, _ settings: NotchCore.Settings = paired()) -> (CalendarService, LiveStates) {
    let calendar = CalendarService(store: store, settings: settings, clock: hands.clock)
    let states = LiveStates(sources: [LiveStates.Source(states: { calendar.states }, expire: { _ in calendar.forgetAnother() })], clock: hands.clock)
    return (calendar, states)
}

@MainActor
@Test func showsTheDayWithoutCopies() async throws {
    let store = SpyStore(), hands = try Hands(morning)
    store.add("standup", to: "work", in: 60, from: morning) {
        ($0.notes, $0.attendees, $0.location) = ("Join https://zoom.us/j/5", 4, " ")
    }
    store.add("gym", to: "personal", in: 75, from: morning) { $0.location = "Gym on Fifth" }
    store.add("copy", to: "personal", in: 60, from: morning) { $0.notes = "x\n\n[calmirror:c2p:8d453cea4d1e2e6d]" }
    store.add("block", to: "work", in: 75, from: morning) { $0.notes = "[calmirror:p2c:18301de691bdbaed]" }
    store.add("holiday", to: "work", in: 0, from: morning) { $0.isAllDay = true }
    store.add("declined", to: "work", in: 0, from: morning) { $0.isDeclined = true }
    store.add("cancelled", to: "work", in: 0, from: morning) { $0.isCancelled = true }
    store.add("other", to: "team", in: 90, from: morning)
    store.add("tomorrow", to: "work", in: 1440, from: morning)
    store.add("wednesday", to: "work", in: 2880, from: morning)
    let (calendar, _) = service(store, hands)
    calendar.reload()
    try await until { !calendar.calendars.isEmpty }
    let day = DaySchedule(events: calendar.events(dayOffset: 0), now: 600)
    #expect(day.events.map(\.title) == ["standup", "gym"] && day.events.map(\.source) == [.work, .personal])
    let standup = day.events[0]
    #expect(standup.start == 660 && standup.end == 690 && standup.attendees == 4 && standup.place == nil && standup.link?.service == .zoom)
    #expect(day.overlap(of: standup)?.event.title == "gym" && day.overlap(of: standup)?.minutes == 15 && day.events[1].place == "Gym on Fifth")
    #expect(calendar.events(dayOffset: 1).map(\.title) == ["tomorrow"] && calendar.events(dayOffset: 2).map(\.title) == ["wednesday"])
    #expect(calendar.choices(for: .work).map(\.title) == ["Home", "Office (Moon)", "Team"])

    // Until both are chosen, all of them are there, each of the kind its account is.
    calendar.settings.personalCalendarID = ""
    try await until { calendar.events(dayOffset: 0).count == 3 }
    #expect(DaySchedule(events: calendar.events(dayOffset: 0), now: nil).events.map(\.source) == [.work, .personal, .work])
}

/// From the warning to the end over midnight, with nothing but the moments the service itself has asked for.
@MainActor
@Test func theStatesComeAtTheirMoments() async throws {
    let store = SpyStore(), evening = morning.addingTimeInterval(13.5 * 3600), hands = try Hands(evening)
    // Five past midnight.
    store.add("night", to: "work", in: 35, for: 20, from: evening)
    let (calendar, states) = service(store, hands)
    calendar.reload()
    try await until { !calendar.calendars.isEmpty }
    var services = NoServices.make()
    (services.calendar, services.states) = (calendar, states)
    var seen: [String] = [], starts: [[Int]] = []
    for _ in 0..<7 {
        let builder = ContentBuilder(services: services, settings: calendar.settings), state = states.active[0]
        seen.append("\(Int(hands.time.value.timeIntervalSince(evening) / 60)) \(state) \(state == .idle ? "" : builder.content(of: state).title)")
        if state == .idle { starts.append(calendar.events(dayOffset: 0).map(\.start)) }
        hands.time.value = try #require(calendar.nextLook)
        calendar.look()
        // The new day is read again.
        try await Task.sleep(for: .milliseconds(30))
    }
    #expect(seen == ["0 idle ", "20 soon In 15 min", "30 soon In 5 min", "34 last Meeting in 0:59", "35 begun The meeting has begun", "38 idle ", "55 idle "])
    #expect(starts == [[], [5], [5]])
}

@MainActor
@Test func settingsDecideWhatIsSoon() async throws {
    let store = SpyStore(), hands = try Hands(morning)
    store.add("gym", to: "personal", in: 10, from: morning)
    let (calendar, states) = service(store, hands)
    calendar.reload()
    try await until { !calendar.calendars.isEmpty }
    #expect(states.active == [.soon] && states.calendar.timeZone.identifier == "Europe/Amsterdam")
    calendar.settings.warnMinutes = 5
    #expect(states.active == [.idle] && calendar.nextLook == morning.addingTimeInterval(300))
    calendar.settings.showsPersonal = false
    hands.time.value = morning.addingTimeInterval(570)
    #expect(states.active == [.idle])
    calendar.settings.showsPersonal = true
    #expect(states.active == [.last])
    calendar.settings.keepsLastMinuteLit = false
    #expect(states.active == [.soon])
}

/// In Amsterdam the clocks go from 2:00 to 3:00 on 2030-03-31, and from 3:00 back to 2:00 on 2030-10-27.
@MainActor
@Test func minutesAreRealWhenTheClocksChange() async throws {
    for (now, start) in [(1_901_148_900.0, 180), (1_919_292_600.0, 130)] {
        // 1:55 in spring, the first 2:50 in autumn.
        let store = SpyStore(), moment = Date(timeIntervalSince1970: now), hands = try Hands(moment)
        store.add("early", to: "work", in: now < 1_910_000_000 ? 5 : 20, from: moment)
        var settings = paired()
        settings.warnMinutes = 30
        let (calendar, states) = service(store, hands, settings)
        calendar.reload()
        try await until { !calendar.calendars.isEmpty }
        var services = NoServices.make()
        (services.calendar, services.states) = (calendar, states)
        #expect(calendar.events(dayOffset: 0).map(\.start) == [start] && states.active == [.soon])
        let content = ContentBuilder(services: services, settings: settings).content(of: .soon)
        #expect(content.title == (start == 180 ? "In 5 min" : "In 20 min") && content.detail == "early")
    }
}

/// The place where the recorder comes in.
@MainActor
@Test func anotherMeetingIsNewsWhileRecording() async throws {
    let store = SpyStore(), hands = try Hands(morning)
    store.add("own", to: "work", in: 0, for: 60, from: morning)
    store.add("other", to: "work", in: 30, for: 60, from: morning)
    let (calendar, states) = service(store, hands)
    calendar.reload()
    try await until { !calendar.calendars.isEmpty }
    let own = try #require(calendar.meeting(at: morning))
    #expect(own.title == "own" && own.end == morning.addingTimeInterval(3600))
    hands.time.value = morning.addingTimeInterval(1800)
    calendar.recording = { OngoingCall(since: morning.addingTimeInterval(-60), eventID: own.id) }
    #expect(states.active == [.begun] && calendar.news(of: .begun)?.isCalm == true)
    // Without the light around a beginning there is only a word about it.
    calendar.settings.keepsLastMinuteLit = false
    #expect(states.active == [.also])
    calendar.forgetAnother()
    #expect(states.active == [.idle])
}

@MainActor
@Test func onlyAClickAsksForAccess() async throws {
    let store = SpyStore(access: .unknown)
    store.add("standup", to: "work", in: 10)
    let calendar = CalendarService(store: store, settings: paired())
    calendar.start()
    defer { calendar.stop() }
    calendar.reload()
    #expect(calendar.access == .unknown && calendar.events(dayOffset: 0).isEmpty && calendar.states.isEmpty && store.requests.value == 0)
    calendar.requestAccess()
    try await until { calendar.access == .granted }
    #expect(store.requests.value == 1 && calendar.states.keys.contains(.soon))
    // Taken away again in the settings of the system.
    store.inner.set(access: .denied)
    calendar.reload()
    #expect(calendar.access == .denied && calendar.states.isEmpty)
}

@MainActor
@Test func aChangeOfTheCalendarIsSeen() async throws {
    let store = SpyStore(), calendar = CalendarService(store: store, settings: paired())
    calendar.start()
    defer { calendar.stop() }
    try await until { !calendar.calendars.isEmpty }
    #expect(calendar.states.isEmpty)
    store.add("new", to: "work", in: 10)
    for _ in 0..<5 { store.inner.changed() }
    try await until { calendar.states.keys.contains(.soon) }
}

/// Through the whole beginning: a click before it, a call after it, a call that has ended.
@MainActor
@Test func theLightGoesOutWhenTheOwnerHasJoined() async throws {
    let store = SpyStore(), hands = try Hands(morning)
    for (id, start) in [("first", 5.0), ("second", 30), ("third", 60)] {
        store.add(id, to: "work", in: start, from: morning) { $0.notes = "https://zoom.us/j/5" }
    }
    let (calendar, states) = service(store, hands)
    var call: OngoingCall?
    calendar.call = { call }
    func active(_ minutes: Double) -> [StateID] {
        hands.time.value = morning.addingTimeInterval(minutes * 60)
        return states.active
    }
    calendar.reload()
    try await until { !calendar.calendars.isEmpty }

    #expect(active(4.5) == [.last])
    calendar.linkOpened("https://zoom.us/j/5")
    #expect(states.active == [.soon] && active(5.5) == [.idle])
    // The same address, but not the same meeting.
    #expect(active(30.5) == [.begun])
    // A voice message, then a call. Only that one is remembered.
    for (seconds, after) in [(12.0, StateID.begun), (30, .idle)] {
        call = OngoingCall(since: hands.time.value, eventID: nil)
        calendar.callsChanged()
        #expect(states.active == [.idle])
        hands.time.value += seconds
        call = nil
        calendar.callsChanged()
        #expect(states.active == [after])
    }

    let id = try #require({ _ = active(61); return calendar.news(of: .begun)?.event.id }())
    #expect(states.active == [.begun])
    calendar.alreadyHere(id)
    #expect(states.active == [.idle])
}
