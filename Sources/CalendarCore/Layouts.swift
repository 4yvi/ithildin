import Foundation

// The numbers behind the drawings of a day, in points. They follow the mock-up and are checked against it.

/// A stretch of a drawing.
public struct Span: Equatable, Sendable {
    public var x, width: Double

    public init(x: Double, width: Double) {
        self.x = x
        self.width = width
    }

    public var end: Double { x + width }
}

/// Where a drawing wider than the panel begins to be seen.
public enum ScrollRules {
    /// "Now" lies a little to the right of the edge, or in the very middle.
    public static func start(at x: Double, viewport: Double, content: Double, isCentred: Bool = false) -> Double {
        clamp(isCentred ? x : x - min(150, viewport * 0.28), viewport: viewport, content: content)
    }

    /// The offset that brings a chosen meeting into view. Nil when it is seen already.
    public static func reveal(_ span: Span, offset: Double, viewport: Double, content: Double, isCentred: Bool = false) -> Double? {
        if isCentred { return clamp(span.x + 4, viewport: viewport, content: content) }
        if span.x >= offset + 30 && span.end <= offset + viewport - 30 { return nil }
        return clamp(span.x - 120, viewport: viewport, content: content)
    }

    public static func clamp(_ offset: Double, viewport: Double, content: Double) -> Double {
        max(0, min(offset, content - viewport))
    }
}

/// A straight scale of time.
public struct TimeScale: Equatable, Sendable {
    public var hours: DayHours
    public var perHour, inset: Double

    public init(_ hours: DayHours, perHour: Double, inset: Double) {
        self.hours = hours
        self.perHour = perHour
        self.inset = inset
    }

    /// The waves, the city and the sky.
    public static func wide(_ hours: DayHours) -> TimeScale { TimeScale(hours, perHour: 120, inset: 34) }

    public func x(_ minute: Int) -> Double { x(Double(minute)) }
    public func x(_ minute: Double) -> Double { (minute - Double(hours.from)) / 60 * perHour + inset }

    public func span(_ event: DayEvent) -> Span { Span(x: x(event.start), width: x(event.end) - x(event.start)) }

    /// Where the first look goes: now, or the first meeting of another day.
    public func start(_ day: DaySchedule) -> Double { x(day.now ?? day.events.first?.start ?? hours.from + 60) }
}

/// One line under another.
public enum AgendaRow: Equatable, Sendable {
    case event(DayEvent)
    /// Between the meetings. `next` is the minutes to the next one.
    case now(minute: Int, next: Int?)
    case free(minutes: Int)

    public static func rows(_ day: DaySchedule) -> [AgendaRow] {
        var rows: [AgendaRow] = [], end: Int?, needsNow = day.now != nil
        func nowRow(_ now: Int) -> AgendaRow { .now(minute: now, next: day.next.map { $0.start - now }) }
        for event in day.events {
            if needsNow, let now = day.now, now < event.start {
                rows.append(nowRow(now))
                needsNow = false
            } else if let end, event.start - end >= 60 {
                rows.append(.free(minutes: event.start - end))
            }
            rows.append(.event(event))
            if day.isNow(event) { needsNow = false }
            end = max(end ?? 0, event.end)
        }
        if needsNow, let now = day.now { rows.append(nowRow(now)) }
        return rows
    }
}

/// A crab walks past signposts.
public struct RoadLayout: Equatable, Sendable {
    public static let height = 132.0
    public private(set) var signs: [Double] = []
    /// Where the crab is. Nil on another day.
    public private(set) var crab: Double?
    public private(set) var width = 0.0

    public init(_ day: DaySchedule) {
        var x = 70.0, end: Int?
        for event in day.events {
            if let end { x += 168 + min(110, Double(max(0, event.start - end)) * 0.45) }
            end = event.end
            signs.append(x)
        }
        width = (signs.last ?? 0) + 220
        guard let now = day.now else { return }
        var place = 26.0
        for (index, event) in day.events.enumerated() {
            let sign = signs[index]
            if now >= event.end {
                if index + 1 < day.events.count, now < day.events[index + 1].start {
                    let gap = Double(max(1, day.events[index + 1].start - event.end))
                    place = sign + 128 + (signs[index + 1] - sign - 160) * Double(now - event.end) / gap
                } else {
                    place = sign + 140
                }
            } else if day.isNow(event), event.id == day.preferred || index == 0 || !day.isNow(day.events[index - 1]) {
                place = sign + 24 + 96 * day.progress(of: event)
            }
        }
        crab = place
    }
}

/// Blocks on a tape of hours, those at the same time under each other.
public struct TapeLayout: Equatable, Sendable {
    public struct Gap: Equatable, Sendable {
        public var span: Span
        public var minutes: Int
    }

    public let scale: TimeScale
    public private(set) var lanes: [Int] = []
    public private(set) var gaps: [Gap] = []
    public var width: Double { scale.x(scale.hours.to) + 30 }
    public var height: Double { 96 + 54 * Double(lanes.max() ?? 0) }

    public init(_ day: DaySchedule) {
        scale = TimeScale(day.hours, perHour: 150, inset: 30)
        var ends: [Int] = [], last = scale.hours.from
        for event in day.events {
            let lane = ends.firstIndex { $0 <= event.start } ?? ends.count
            if lane == ends.count { ends.append(event.end) } else { ends[lane] = event.end }
            lanes.append(lane)
        }
        for (start, end) in day.events.map({ ($0.start, $0.end) }) + [(scale.hours.to, 0)] {
            if start - last >= 60 {
                gaps.append(Gap(span: Span(x: scale.x(last), width: scale.x(start) - scale.x(last)), minutes: start - last))
            }
            last = max(last, end)
        }
    }

    public func top(lane: Int) -> Double { 30 + Double(lane) * 56 }

    public func block(_ event: DayEvent) -> Span {
        let span = scale.span(event)
        return Span(x: span.x, width: max(4, span.width - 3))
    }
}

/// A dial that slides under a needle.
public struct RadioLayout: Equatable, Sendable {
    public static let perMinute = 3.0
    public let hours: DayHours
    public let stations: [Span]
    /// Without the empty halves at the ends.
    public var width: Double { Double(hours.to - hours.from) * Self.perMinute }

    public init(_ day: DaySchedule) {
        let hours = day.hours, events = day.events
        self.hours = hours
        stations = events.indices.map { index in
            let next = index + 1 < events.count ? events[index + 1].start : .max
            let from = Double(events[index].start - hours.from) * Self.perMinute
            let to = Double(min(events[index].end, next) - hours.from) * Self.perMinute
            return Span(x: from, width: max(4, to - from - 2))
        }
    }

    public func x(_ minute: Int) -> Double { Double(minute - hours.from) * Self.perMinute }

    public func minute(at offset: Double) -> Int {
        min(hours.to, max(hours.from, Int((Double(hours.from) + offset / Self.perMinute).rounded())))
    }
}

/// A recording of the day: loud where there are meetings.
public struct SoundLayout: Equatable, Sendable {
    public struct Bar: Equatable, Sendable {
        public var x, height: Double
        public var minute: Int
        /// The index of the meeting that sounds.
        public var event: Int?
    }

    public let scale: TimeScale
    public let bars: [Bar]
    public let labels: [Double]
    public var width: Double { scale.x(scale.hours.to) + 34 }

    public init(_ day: DaySchedule) {
        let scale = TimeScale.wide(day.hours), events = day.events
        self.scale = scale
        bars = (0..<(scale.hours.to - scale.hours.from) / 5).map { index in
            let minute = scale.hours.from + index * 5
            let noise = abs(sin(Double(index) * 12.9898) * 43758.5453).truncatingRemainder(dividingBy: 1)
            let event = events.firstIndex { $0.start <= minute && minute < $0.end }
            var height = 3 + noise * 5
            if let event {
                let rise = Double(minute - events[event].start + 6) / 14, fall = Double(events[event].end - minute + 2) / 14
                height = 14 + noise * 50 * min(1, rise, fall)
            }
            return Bar(x: scale.x(minute), height: height, minute: minute, event: event)
        }
        labels = events.indices.map { Self.labelWidth($0, events, scale) }
    }

    private static func labelWidth(_ index: Int, _ events: [DayEvent], _ scale: TimeScale) -> Double {
        let room = index + 1 < events.count ? scale.x(events[index + 1].start) - scale.x(events[index].start) : 190
        return max(64, min(190, room - 8))
    }

    public func hit(_ event: DayEvent) -> Span {
        let span = scale.span(event)
        return Span(x: span.x - 3, width: span.width + 2)
    }
}

/// Every meeting is a house, the longer the higher.
public struct CityLayout: Equatable, Sendable {
    public struct House: Equatable, Sendable {
        public var span: Span
        public var height: Double

        public init(span: Span, height: Double) {
            self.span = span
            self.height = height
        }
    }

    public static let height = 178.0
    public let scale: TimeScale
    public private(set) var houses: [House] = []
    public private(set) var labels: [Double] = []
    /// The dark ones behind.
    public private(set) var backdrop: [House] = []
    public private(set) var crab: Double?
    public private(set) var width = 0.0

    public init(_ day: DaySchedule) {
        scale = .wide(day.hours)
        var end = 0.0
        for event in day.events {
            let span = scale.span(event), x = max(span.x, end + 8), width = max(58, span.width - 6)
            end = x + width
            houses.append(House(span: Span(x: x, width: width), height: 46 + min(62, Double(event.end - event.start) * 0.8)))
        }
        width = max(scale.x(scale.hours.to) + 34, end + 150)
        labels = houses.indices.map { index in
            let next = index + 1 < houses.count ? houses[index + 1].span.x : .infinity
            return max(58, min(190, next - houses[index].span.x - 8))
        }
        var x = 6.0, index = 0
        while x < width {
            let wide = Double(26 + index * 37 % 30)
            backdrop.append(House(span: Span(x: x, width: wide), height: Double(14 + index * 53 % 44)))
            x += wide + 4 + Double(index * 29 % 22)
            index += 1
        }
        guard let now = day.now else { return }
        if let current = day.current, let index = day.events.firstIndex(of: current) {
            crab = houses[index].span.x + houses[index].span.width * day.progress(of: current)
        } else {
            crab = scale.x(now)
        }
    }

    public var start: Double { crab ?? houses.first?.span.x ?? 0 }
}

/// Meetings are planets along a path.
public struct SpaceLayout: Equatable, Sendable {
    public enum Side: String, Sendable {
        case left, center, right
    }

    public struct Planet: Equatable, Sendable {
        public var x, y, radius: Double
        public var label: Span
        public var side: Side
    }

    public static let height = 152.0
    public let scale: TimeScale
    public private(set) var planets: [Planet] = []
    /// The dots of the path, as corners of squares of 3 points.
    public private(set) var path: [(x: Double, y: Double)] = []
    public var width: Double { scale.x(scale.hours.to) + 60 }

    public init(_ day: DaySchedule) {
        scale = .wide(day.hours)
        path = stride(from: 10.0, to: width, by: 11).map { ($0, (Self.y($0) + 0.5).rounded(.down)) }
        let events = day.events, scale = scale
        let middles = events.map { scale.x(Double($0.start + $0.end) / 2) }
        /// Two close neighbours share the room between them.
        func border(_ index: Int, _ x: Double) -> Double? {
            guard middles.indices.contains(index), abs(middles[index] - x) < 170 else { return nil }
            return (middles[index] + x) / 2
        }
        planets = events.indices.map { index in
            let x = middles[index], before = border(index - 1, x), after = border(index + 1, x)
            let left = before.map { $0 + 5 } ?? after.map { $0 - 155 } ?? x - 85
            let width = if let before, let after { after - before - 10 } else { before != nil || after != nil ? 150.0 : 170 }
            return Planet(
                x: x, y: Self.y(x), radius: 14 + Double(events[index].end - events[index].start) / 5,
                label: Span(x: left, width: max(20, width)), side: before != nil ? .left : after != nil ? .right : .center
            )
        }
    }

    public static func y(_ x: Double) -> Double { 54 + 20 * sin(x / 105) }

    public static func == (a: SpaceLayout, b: SpaceLayout) -> Bool { a.scale == b.scale && a.planets == b.planets }
}
