import Foundation

/// What a copy has to be at the very moment it is written to.
public struct MirrorReference: Equatable, Sendable {
    public var direction: Direction
    public var hash: String
    public var calendarID: String
    public var start: Date
    /// What was in it when it was planned.
    var content: Fingerprint

    init(direction: Direction, hash: String, calendarID: String, start: Date, content: Fingerprint) {
        self.direction = direction
        self.hash = hash
        self.calendarID = calendarID
        self.start = start
        self.content = content
    }
}

/// The event is not the copy it was planned to be. It stays as it is, the run goes on without it.
public struct NotOurs: Error, Equatable {
    public enum Reason: Sendable {
        case gone, otherCalendar, otherMark, otherStart, otherContent, hasPeople, repeats
    }

    public var reason: Reason

    public init(_ reason: Reason) { self.reason = reason }
}

public enum MirrorCheck {
    /// Copies are made without people and without repeating. Whatever has them has been made something else by its owner.
    public static func isPlain(_ event: CalendarEvent) -> Bool { (event.attendees ?? 0) == 0 && !event.isRecurring }

    /// To be asked with the event as it has just been read. Throws `NotOurs`.
    public static func check(_ event: CalendarEvent?, in calendarID: String?, is expected: MirrorReference) throws {
        guard let event else { throw NotOurs(.gone) }
        if calendarID != expected.calendarID { throw NotOurs(.otherCalendar) }
        guard let mark = Marker.parse(event.notes), mark.direction == expected.direction, mark.hash == expected.hash else {
            throw NotOurs(.otherMark)
        }
        if (event.attendees ?? 0) > 0 { throw NotOurs(.hasPeople) }
        if event.isRecurring { throw NotOurs(.repeats) }
        if abs(event.start.timeIntervalSince(expected.start)) > 1 { throw NotOurs(.otherStart) }
        if Fingerprint(event) != expected.content { throw NotOurs(.otherContent) }
    }
}
