import Foundation
@testable import SyncCore

/// Two made-up calendars and what happens to them, the same for the same number. The engine of CalMirror has gone through
/// the very same ones, see `PlanTests`.
struct RandomCalendars {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    let store = InMemoryStore()
    private(set) var settings = SyncSettings()
    private var seed: UInt64

    init(_ number: Int) {
        seed = UInt64(number) &* 7919 &+ 17
        settings.personalToCorp = chance(9)
        settings.corpToPersonal = chance(9)
        settings.skipAllDay = chance(7)
        settings.skipFree = chance(7)
        settings.excludeKeywords = chance(5) ? ["gift", ""] : []
        settings.maxDeletesPerRun = 10_000
        for index in 0..<(5 + roll(25)) { store.add(event("p\(index)"), to: "personal") }
        for index in 0..<(5 + roll(25)) { store.add(event("c\(index)"), to: "corp") }
    }

    /// SplitMix64.
    private mutating func roll(_ limit: Int) -> Int {
        seed &+= 0x9e37_79b9_7f4a_7c15
        var mixed = seed
        mixed = (mixed ^ (mixed >> 30)) &* 0xbf58_476d_1ce4_e5b9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94d0_49bb_1331_11eb
        return Int((mixed ^ (mixed >> 31)) % UInt64(limit))
    }

    private mutating func chance(_ ofTen: Int) -> Bool { roll(10) < ofTen }

    private mutating func event(_ id: String) -> CalendarEvent {
        // Far enough from the ends of the window, the zone of the machine must not matter.
        let hours = chance(1) ? -24 * 20 : chance(1) ? 24 * 60 : roll(24 * 34) - 24 * 5
        let start = Self.now.addingTimeInterval(Double(hours * 3600 + roll(4) * 900)), titles = ["Busy", "Dentist", "Gift for Ann", "Plan", ""]
        return CalendarEvent(
            id: id, key: "\(id)@\(Int(start.timeIntervalSince1970))", title: titles[roll(5)], start: start,
            end: start.addingTimeInterval(Double((1 + roll(6)) * 900)), isAllDay: chance(1),
            location: chance(5) ? "Room \(roll(9))" : nil, notes: chance(5) ? [" agenda\r\nline ", "", "  "][roll(3)] : nil,
            url: chance(3) ? URL(string: "https://calls.example/\(roll(99))") : nil, isBusy: !chance(1), isDeclined: chance(1),
            isCancelled: chance(1)
        )
    }

    /// What people and servers do between two runs. The copies are only deleted, and rewritten the way
    /// servers do it: when people change them we do not follow CalMirror any more, see `SafetyTests`.
    mutating func live() {
        for calendar in ["personal", "corp"] {
            for event in store.events[calendar] ?? [] {
                let isCopy = event.notes?.contains("[calmirror:") == true
                switch roll(12) {
                case 0: store.remove(id: event.id)
                case 1 where !isCopy: store.modify(id: event.id) { $0.title += "!" }
                case 2 where !isCopy: store.modify(id: event.id) { $0.end = $0.end.addingTimeInterval($0.isAllDay ? 86400 : 1800) }
                case 3: store.modify(id: event.id) { $0.notes = $0.notes.map { $0.replacingOccurrences(of: "\n", with: "\r\n ") } }
                case 4 where !isCopy: store.modify(id: event.id) { $0.notes = nil }
                case 5 where !isCopy:
                    var twin = event
                    twin.id += "-twin"
                    store.add(twin, to: calendar)
                case 6 where !isCopy: store.modify(id: event.id) { $0.isBusy.toggle() }
                default: break
                }
            }
            store.add(event("late-\(calendar)"), to: calendar)
        }
    }

    /// FNV-1a of everything that has been written.
    var digest: String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in store.log.joined(separator: "\n").utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        return String(hash, radix: 16)
    }
}
