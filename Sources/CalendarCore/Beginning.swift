import Foundation

/// A call or a recording that is on.
public struct OngoingCall: Equatable, Sendable {
    public var since: Date
    /// The meeting it belongs to, when that is known.
    public var eventID: String?

    public init(since: Date, eventID: String?) {
        self.since = since
        self.eventID = eventID
    }
}

/// A meeting that has just begun without the owner.
public struct Beginning: Equatable, Sendable {
    public var meeting: Meeting
    /// He is in another call that goes on: it is said, but not over and over.
    public var isCalm: Bool
}

extension Agenda {
    /// How long a beginning is told about.
    public static let newsTime: TimeInterval = 180
    /// Whoever joins sooner joins something else.
    public static let earliestJoin: TimeInterval = 600

    /// `joined`: the meetings the owner is known to be in. Those of the same minute and the ones before need no light either:
    /// he has chosen.
    public func beginning(now: Date, joined: Set<String>, calls: [OngoingCall]) -> Beginning? {
        let fresh = meetings.filter { Self.hasJustBegun($0, now: now) }
        let chosen = fresh.last { Self.isJoined($0, joined, calls) }.map { Self.minute($0.start) }
        guard let newest = fresh.last.map({ Self.minute($0.start) }), chosen.map({ $0 < newest }) ?? true else { return nil }
        return Self.preferred(fresh.filter { Self.minute($0.start) == newest }).map { Beginning(meeting: $0, isCalm: !calls.isEmpty) }
    }

    /// The owner has joined what begins next, or something else of the same minute.
    public func isNextJoined(now: Date, joined: Set<String>, calls: [OngoingCall]) -> Bool {
        guard let next = next(after: now), next.start.timeIntervalSince(now) <= Self.earliestJoin else { return false }
        return meetings.contains { Self.minute($0.start) == Self.minute(next.start) && Self.isJoined($0, joined, calls) }
    }

    /// Those a click on this address joins now. In the morning it only looks at the meeting of the afternoon.
    public func joinable(at address: String, now: Date) -> [Meeting] {
        meetings.filter { meeting in
            let left = meeting.start.timeIntervalSince(now)
            return meeting.link?.url.absoluteString == address && left <= Self.earliestJoin && left > -Self.newsTime
        }
    }

    /// Those that were on already when one of these has begun.
    public func joined(by calls: [OngoingCall], now: Date) -> [Meeting] {
        meetings.filter { meeting in Self.hasJustBegun(meeting, now: now) && calls.contains { $0.since >= meeting.start } }
    }

    /// Whether the meeting of a call is on. One that was joined earlier than `earlyEntry` did not know its meeting yet.
    public func hasMeeting(of call: OngoingCall, at now: Date) -> Bool {
        meetings.contains { meeting in
            guard meeting.start <= now && now < meeting.end else { return false }
            return call.eventID.map { $0 == meeting.id } ?? (call.since >= meeting.start.addingTimeInterval(-Self.earliestJoin))
        }
    }

    /// Of those that begin together the one that can be joined.
    static func preferred(_ meetings: [Meeting]) -> Meeting? {
        meetings.first { $0.link?.isCall == true } ?? meetings.first { $0.link != nil } ?? meetings.first
    }

    private static func hasJustBegun(_ meeting: Meeting, now: Date) -> Bool {
        meeting.start <= now && now.timeIntervalSince(meeting.start) < newsTime
    }

    private static func isJoined(_ meeting: Meeting, _ joined: Set<String>, _ calls: [OngoingCall]) -> Bool {
        joined.contains(meeting.id) || calls.contains { call in
            if call.since >= meeting.start { return true }
            return call.since >= meeting.start.addingTimeInterval(-earliestJoin) && (call.eventID ?? meeting.id) == meeting.id
        }
    }

    private static func minute(_ date: Date) -> Int { Int((date.timeIntervalSince1970 / 60).rounded(.down)) }
}
