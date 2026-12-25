import Foundation
import IthildinKit
import Testing
@testable import CalendarCore

private struct Golden: Decodable {
    struct Event: Decodable {
        var day, start, end: Int
        var title, source: String
    }

    struct View: Decodable {
        var start, width, height, crab: Double?
        /// Left, top, width, height: only those the mock-up sets.
        var items, gaps, labels, backdrop: [[Double?]]?
        var bars, path: [[Double]]?
        var sizes: [Double]?
        var sides: [String]?
    }

    struct Case: Decodable {
        var day: Int
        var now: Int?
        var meeting: Int
        var views: [String: View]
    }

    struct Bit: Decodable {
        var numbers: [Double] = []
        var color = ""

        init(from decoder: any Decoder) throws {
            var list = try decoder.unkeyedContainer()
            for _ in 0..<4 { numbers.append(try list.decode(Double.self)) }
            color = try list.decode(String.self)
        }
    }

    var events: [Event]
    var cases: [Case]
    var thumbnails: [String: [Bit]]

    static func load() throws -> Golden {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../Fixtures/calendar/layouts.json").standardizedFileURL
        return try JSONDecoder().decode(Golden.self, from: Data(contentsOf: url))
    }

    func schedule(_ item: Case) -> DaySchedule {
        let events = events.enumerated().filter { $1.day == item.day }.map { index, event in
            DayEvent(id: "\(index)", title: event.title, start: event.start, end: event.end, source: .init(rawValue: event.source) ?? .work)
        }
        return DaySchedule(events: events, now: item.now, preferred: "\(item.meeting)")
    }
}

private func same(_ a: [Double], _ b: [Double?]?, _ comment: Comment) {
    #expect(a.count == b?.count, comment)
    for (x, y) in zip(a, b ?? []) { #expect(abs(x - (y ?? .infinity)) < 1e-3, comment) }
}

@Test func drawingsMatchTheMockup() throws {
    let golden = try Golden.load()
    #expect(golden.cases.count == 10)
    for item in golden.cases {
        let day = golden.schedule(item), name = "day \(item.day) at \(item.now ?? 0)"
        func column(_ view: String, _ index: Int, _ list: KeyPath<Golden.View, [[Double?]]?> = \.items) -> [Double?]? {
            item.views[view]?[keyPath: list]?.map { $0[index] }
        }
        func whole(_ view: String, _ width: Double, _ height: Double, _ start: Double?) {
            same([width, height] + (start.map { [$0] } ?? []), [item.views[view]?.width, item.views[view]?.height]
                + (start == nil ? [] : [item.views[view]?.start]), "\(view), \(name)")
        }

        let road = RoadLayout(day)
        same(road.signs, column("road", 0), "road, \(name)")
        whole("road", road.width, RoadLayout.height, road.crab)
        #expect((road.crab == nil) == (item.views["road"]?.crab == nil))

        let tape = TapeLayout(day)
        whole("tape", tape.width, tape.height, tape.scale.start(day))
        same(day.events.map { tape.block($0).x }, column("tape", 0), "tape, \(name)")
        same(tape.lanes.map(tape.top), column("tape", 1), "tape lanes, \(name)")
        same(day.events.map { tape.block($0).width }, column("tape", 2), "tape widths, \(name)")
        same(tape.gaps.map(\.span.x), column("tape", 0, \.gaps), "gaps, \(name)")
        same(tape.gaps.map(\.span.width), column("tape", 2, \.gaps), "gap widths, \(name)")

        let radio = RadioLayout(day)
        same([radio.width, radio.x(day.now ?? day.events[0].start)], [item.views["radio"]?.width, item.views["radio"]?.start], "radio, \(name)")
        same(radio.stations.map(\.x), column("radio", 0), "radio, \(name)")
        same(radio.stations.map(\.width), column("radio", 2), "radio widths, \(name)")

        let sound = SoundLayout(day)
        whole("sound", sound.width, 140, sound.scale.start(day))
        same(sound.bars.flatMap { [$0.x, $0.height] }, item.views["sound"]?.bars?.flatMap { $0 }, "sound, \(name)")
        same(day.events.map { sound.hit($0).x }, column("sound", 0), "sound, \(name)")
        same(day.events.map { sound.hit($0).width }, column("sound", 2), "sound widths, \(name)")
        same(sound.labels, column("sound", 2, \.labels), "sound labels, \(name)")

        let city = CityLayout(day)
        whole("city", city.width, CityLayout.height, city.start)
        same(city.houses.map(\.span.x), column("city", 0), "city, \(name)")
        same(city.houses.map(\.span.width), column("city", 2), "city widths, \(name)")
        same(city.houses.map(\.height), column("city", 3), "city heights, \(name)")
        same(city.labels, column("city", 2, \.labels), "city labels, \(name)")
        same(city.backdrop.flatMap { [$0.span.x, $0.span.width, $0.height] },
             item.views["city"]?.backdrop?.flatMap { [$0[0], $0[2], $0[3]] }, "city backdrop, \(name)")

        let space = SpaceLayout(day)
        whole("space", space.width, SpaceLayout.height, space.scale.start(day))
        same(space.planets.map(\.x), column("space", 0), "space, \(name)")
        same(space.planets.map(\.y), column("space", 1), "space, \(name)")
        same(space.planets.map { ($0.radius * 2 / 3 + 0.5).rounded(.down) }, item.views["space"]?.sizes, "space sizes, \(name)")
        same(space.planets.map(\.label.x), column("space", 0, \.labels), "space labels, \(name)")
        same(space.planets.map(\.label.width), column("space", 2, \.labels), "space label widths, \(name)")
        #expect(space.planets.map(\.side.rawValue) == item.views["space"]?.sides)
        same(space.path.flatMap { [$0.x, $0.y] }, item.views["space"]?.path?.flatMap { $0 }, "path, \(name)")
    }
}

@Test(arguments: CalendarStyle.allCases)
func thumbnailsMatchTheMockup(style: CalendarStyle) throws {
    let golden = try #require(try Golden.load().thumbnails[style.rawValue]), blocks = Thumbnails.blocks(style)
    #expect(blocks.count == golden.count)
    // The order inside a group of equal squares does not matter.
    func key(_ block: Thumbnails.Block) -> String {
        [block.x, block.y, block.width, block.height, block.color.r, block.color.g, block.color.b, block.color.a]
            .map { String(format: "%.3f", $0) }.joined(separator: " ")
    }
    let expected = try golden.map { bit -> Thumbnails.Block in
        let color = bit.color.count == 9 ? RGBA(hex: 0xffffff, alpha: 48.0 / 255) : try #require(RGBA(hexString: bit.color))
        return Thumbnails.Block(bit.numbers[0], bit.numbers[1], bit.numbers[2], bit.numbers[3], color)
    }
    #expect(blocks.map(key).sorted() == expected.map(key).sorted())
}

private func event(_ id: String, _ start: Int, _ end: Int) -> DayEvent {
    DayEvent(id: id, title: id, start: start, end: end, source: .work)
}

@Test func threeAtOnceDoNotCoverEachOther() {
    let day = DaySchedule(events: [event("a", 600, 720), event("b", 610, 640), event("c", 620, 660), event("d", 640, 700)], now: nil)
    #expect(TapeLayout(day).lanes == [0, 1, 2, 1])
    #expect(TapeLayout(day).height == 204)
}

@Test func anEmptyDayAndALongOneCanBeDrawn() {
    for now in [nil, 30, 1435] as [Int?] {
        let empty = DaySchedule(events: [], now: now)
        #expect(RoadLayout(empty).signs.isEmpty && CityLayout(empty).houses.isEmpty && SpaceLayout(empty).planets.isEmpty)
        #expect(TapeLayout(empty).width > 0 && RadioLayout(empty).width > 0 && !SoundLayout(empty).bars.isEmpty)
        #expect(AgendaRow.rows(empty).count == (now == nil ? 0 : 1))
    }
    let long = DaySchedule(events: [event("early", 435, 450), event("late", 1270, 1440)], now: 700)
    #expect(long.hours == DayHours(from: 420, to: 1440))
    #expect(TapeLayout(long).block(long.events[0]).x >= 30)
}

@Test func scrollsBothWaysFromNow() {
    #expect(ScrollRules.start(at: 500, viewport: 590, content: 2000) == 350)
    #expect(ScrollRules.start(at: 100, viewport: 590, content: 2000) == 0)
    #expect(ScrollRules.start(at: 1990, viewport: 590, content: 2000) == 1410)
    #expect(ScrollRules.start(at: 594, viewport: 590, content: 2750, isCentred: true) == 594)
    #expect(ScrollRules.reveal(Span(x: 500, width: 80), offset: 350, viewport: 590, content: 2000) == nil)
    #expect(ScrollRules.reveal(Span(x: 900, width: 80), offset: 350, viewport: 590, content: 2000) == 780)
    #expect(ScrollRules.reveal(Span(x: 40, width: 80), offset: 350, viewport: 590, content: 2000) == 0)
}
