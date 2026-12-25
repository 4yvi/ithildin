/// The meetings of a day as they stand at a moment.
public struct DaySchedule: Equatable, Sendable {
    public enum Phase: Sendable {
        case past, now, ahead
    }

    /// In the order they begin.
    public let events: [DayEvent]
    /// The minute it is. Nil on any day but today.
    public let now: Int?
    /// The meeting on the call. When two run at once, it is the current one.
    public let preferred: String?

    public init(events: [DayEvent], now: Int?, preferred: String? = nil) {
        self.events = events.enumerated()
            .sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }.map(\.element)
        self.now = now
        self.preferred = preferred
    }

    public func phase(of event: DayEvent) -> Phase {
        guard let now else { return .ahead }
        // One without a length is on for the minute it is at.
        if event.start == now { return .now }
        return event.end <= now ? .past : event.start < now ? .now : .ahead
    }

    public func isPast(_ event: DayEvent) -> Bool { phase(of: event) == .past }
    public func isNow(_ event: DayEvent) -> Bool { phase(of: event) == .now }

    public var running: [DayEvent] { events.filter(isNow) }

    public var current: DayEvent? { running.first { $0.id == preferred } ?? running.first }

    /// The last one to begin besides the current one.
    public var another: DayEvent? {
        let current = current
        return running.last { $0.id != current?.id }
    }

    public var next: DayEvent? {
        guard let now else { return events.first }
        return events.first { $0.start > now }
    }

    public func event(_ id: String?) -> DayEvent? { events.first { $0.id == id } }

    /// Another meeting at the same time, and for how many minutes.
    public func overlap(of event: DayEvent) -> (event: DayEvent, minutes: Int)? {
        events.first { $0.id != event.id && $0.start < event.end && event.start < $0.end }
            .map { ($0, min(event.end, $0.end) - max(event.start, $0.start)) }
    }

    /// From 0 to 1.
    public func progress(of event: DayEvent) -> Double {
        guard let now, event.end > event.start else { return 0 }
        return max(0, min(1, Double(now - event.start) / Double(event.end - event.start)))
    }

    /// The hours a drawing covers: 9 to 21, and more when the day is longer.
    public var hours: DayHours {
        let minutes = events.flatMap { [$0.start, $0.end] } + (now.map { [$0] } ?? [])
        let first = min(540, minutes.min() ?? 540), last = max(1260, minutes.max() ?? 1260)
        return DayHours(from: first / 60 * 60, to: min(1440, (last + 59) / 60 * 60))
    }
}

/// Whole hours, in minutes.
public struct DayHours: Equatable, Sendable {
    public var from, to: Int

    public init(from: Int = 540, to: Int = 1260) {
        self.from = from
        self.to = to
    }

    public var marks: [Int] { Array(stride(from: from, through: to, by: 60)) }
}
