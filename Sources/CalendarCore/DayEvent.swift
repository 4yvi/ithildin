import Foundation

/// A meeting on one day. Times are minutes from the beginning of the day, so that a day is easy to draw and to test.
public struct DayEvent: Equatable, Hashable, Sendable, Identifiable {
    public enum Source: String, Codable, Sendable {
        case work, personal
    }

    public var id: String
    public var title: String
    public var start, end: Int
    public var source: Source
    public var attendees: Int?
    public var place: String?
    public var link: MeetingLink?
    /// The real moment, also when it was the day before. Nil for a made-up event.
    public var begins: Date?

    public init(
        id: String, title: String, start: Int, end: Int, source: Source, attendees: Int? = nil, place: String? = nil,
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

    /// The part of an event that falls on `day`. Nil when none does.
    public init?(
        id: String, title: String, from: Date, to: Date, on day: Date, calendar: Calendar, source: Source,
        attendees: Int? = nil, place: String? = nil, link: MeetingLink? = nil
    ) {
        let midnight = calendar.startOfDay(for: day)
        guard let next = calendar.date(byAdding: .day, value: 1, to: midnight), from < next, to > midnight || from == midnight
        else { return nil }
        // By the clock on the wall: on the day the clocks change the minutes since midnight would lie.
        func minute(_ date: Date) -> Int { calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date) }
        let start = from < midnight ? 0 : minute(from)
        var end = to >= next ? 1440 : minute(to)
        let begin = max(from, midnight), length = Int(to.timeIntervalSince(begin) / 60)
        if length <= 0 {
            end = start
        } else if to < next, Self.isSecondPass(to, since: begin, calendar.timeZone) {
            // An hour that comes twice: its second pass shows the time of the first one. Then the real length counts.
            end = min(1440, start + length)
        }
        self.init(
            id: id, title: title, start: start, end: end,
            source: source, attendees: attendees, place: place, link: link
        )
    }
}

private extension DayEvent {
    /// The clocks have been put back since `begin`, and `date` shows a time that was there before.
    static func isSecondPass(_ date: Date, since begin: Date, _ zone: TimeZone) -> Bool {
        let before = zone.secondsFromGMT(for: begin), step = before - zone.secondsFromGMT(for: date)
        return step > 0 && zone.secondsFromGMT(for: date.addingTimeInterval(-Double(step))) == before
    }
}

/// A moment of the day.
public struct DayTime: Equatable, Sendable {
    public var minute: Int
    public var second: Int

    public init(minute: Int, second: Int = 0) {
        self.minute = minute
        self.second = second
    }

    public init(_ date: Date, calendar: Calendar) {
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        self.init(minute: (parts.hour ?? 0) * 60 + (parts.minute ?? 0), second: parts.second ?? 0)
    }

    public func seconds(until minute: Int) -> Int { (minute - self.minute) * 60 - second }
}

/// The days one can look at: today, tomorrow and the next working day after it.
public enum DayTabs {
    public static func offsets(today: Date, calendar: Calendar) -> [Int] {
        for offset in 2...7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
            if !calendar.isDateInWeekend(day) { return [0, 1, offset] }
        }
        return [0, 1, 2]
    }
}
