import Foundation

/// The copies this program knows to be its own: they have been made by it, or found next to the event they are a copy of.
/// People copy events together with the mark in their notes and make something else of them, so the mark alone does not
/// allow to delete anything. No titles and no notes are kept here.
public struct Journal: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        /// The calendar the copy is in.
        var calendar: String
        /// All that the copy, and those made after it was gone, have been known by. The latest is the last.
        var ids: [String]
        var start: Date
        /// The day of a copy that lasts all day: its start moves with the time zone.
        var day: String?
        /// It has been read back from the calendar with its mark.
        var wasSeen: Bool
    }

    private var entries: [String: Entry] = [:]

    public init() {}

    public var isEmpty: Bool { entries.isEmpty }

    private static func name(_ direction: Direction, _ hash: String) -> String { direction.rawValue + ":" + hash }

    /// Nil also when the copy was in another calendar.
    func entry(_ direction: Direction, _ hash: String, in calendar: String) -> Entry? {
        entries[Self.name(direction, hash)].flatMap { $0.calendar == calendar ? $0 : nil }
    }

    mutating func note(_ copy: MirrorReference, id: String, isAllDay: Bool, wasSeen: Bool) {
        let old = entry(copy.direction, copy.hash, in: copy.calendarID)?.ids ?? []
        entries[Self.name(copy.direction, copy.hash)] = Entry(
            calendar: copy.calendarID, ids: (old.filter { $0 != id } + [id]).suffix(4), start: copy.start,
            day: isAllDay ? Self.day(copy.start) : nil, wasSeen: wasSeen
        )
    }

    mutating func forget(_ direction: Direction, _ hash: String) { entries[Self.name(direction, hash)] = nil }

    /// Far behind the window nothing is looked at any more.
    mutating func forget(before date: Date) { entries = entries.filter { $0.value.start >= date } }

    static func day(_ date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
    }
}

extension Journal.Entry {
    func isAtStart(of event: CalendarEvent) -> Bool {
        if let day, event.isAllDay { return day == Journal.day(event.start) }
        return abs(start.timeIntervalSince(event.start)) <= 1
    }
}
