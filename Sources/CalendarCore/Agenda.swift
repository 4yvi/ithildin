import Foundation

/// A meeting with its real beginning and end.
public struct Meeting: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var start, end: Date
    public var source: DayEvent.Source
    public var attendees: Int?
    public var place: String?
    public var link: MeetingLink?

    public init(
        id: String, title: String, start: Date, end: Date, source: DayEvent.Source, attendees: Int? = nil, place: String? = nil,
        link: MeetingLink? = nil
    ) {
        self.id = id
        self.title = title
        self.start = start
        self.end = max(start, end)
        self.source = source
        self.attendees = attendees
        self.place = place
        self.link = link
    }
}

/// The meetings of the next days. Counts in real time, so midnight and the change of the clocks are nothing special.
public struct Agenda: Equatable, Sendable {
    /// How close the next meeting is, and since when.
    public enum Approach: Equatable, Sendable {
        case soon(since: Date)
        case lastMinute(since: Date)
    }

    /// A call entered this long before a meeting begins is taken to be that meeting.
    public static let earlyEntry: TimeInterval = 180

    /// In the order they begin.
    public let meetings: [Meeting]

    public init(_ meetings: [Meeting] = []) {
        self.meetings = meetings.enumerated()
            .sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }.map(\.element)
    }

    public func filter(_ isShown: (Meeting) -> Bool) -> Agenda { Agenda(meetings.filter(isShown)) }

    public func events(on day: Date, calendar: Calendar) -> [DayEvent] {
        meetings.compactMap { meeting in
            var event = DayEvent(
                id: meeting.id, title: meeting.title, from: meeting.start, to: meeting.end, on: day, calendar: calendar,
                source: meeting.source, attendees: meeting.attendees, place: meeting.place, link: meeting.link
            )
            event?.begins = meeting.start
            return event
        }
    }

    /// The meeting of a call entered now. One that begins within `earlyEntry` comes before what is still on: whoever
    /// joins then joins the next one. Otherwise the one that is on, when there are several the last to begin.
    public func meeting(at now: Date) -> Meeting? {
        if let next = next(after: now), next.start.timeIntervalSince(now) <= Self.earlyEntry { return next }
        return meetings.last { $0.start <= now && now < $0.end }
    }

    /// When several begin together, the one that can be joined.
    public func next(after now: Date) -> Meeting? {
        let ahead = meetings.filter { $0.start > now }
        return Self.preferred(ahead.filter { $0.start == ahead.first?.start })
    }

    public func approach(now: Date, warnMinutes: Int, hasLastMinute: Bool) -> Approach? {
        guard let start = next(after: now)?.start else { return nil }
        let left = start.timeIntervalSince(now)
        if hasLastMinute && left <= 60 { return .lastMinute(since: start.addingTimeInterval(-60)) }
        let warning = Double(warnMinutes * 60)
        return left <= warning ? .soon(since: start.addingTimeInterval(-warning)) : nil
    }

    /// The latest meeting that has begun after `since`, within the last minute: an older beginning is no news any more.
    public func begun(after since: Date, now: Date, except id: String?) -> Meeting? {
        meetings.last { $0.id != id && $0.start > since && $0.start <= now && now.timeIntervalSince($0.start) < 60 }
    }

    /// When something here will be different again: a warning, the last minute, a beginning, the end of the news
    /// about it, an end or another day.
    public func nextMoment(after now: Date, warnMinutes: Int, hasLastMinute: Bool, calendar: Calendar) -> Date? {
        var moments: [Date] = []
        for meeting in meetings {
            moments += [meeting.start.addingTimeInterval(-Double(warnMinutes * 60)), meeting.start, meeting.end]
            if hasLastMinute { moments += [meeting.start.addingTimeInterval(-60), meeting.start.addingTimeInterval(Self.newsTime)] }
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) {
            moments.append(calendar.startOfDay(for: tomorrow))
        }
        return moments.filter { $0 > now }.min()
    }
}
