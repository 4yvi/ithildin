import Foundation

/// The time and the calendar it is counted in. Tests bring their own.
struct WallClock: Sendable {
    var now: @Sendable () -> Date
    var calendar: @Sendable () -> Calendar

    static let live = WallClock(now: { Date() }, calendar: { .current })
}

extension Timer {
    /// Once, at that moment. Nil for no moment.
    @MainActor
    static func once(at date: Date?, tolerance: TimeInterval = 0, _ action: @escaping @MainActor () -> Void) -> Timer? {
        guard let date else { return nil }
        let timer = Timer(fire: date, interval: 0, repeats: false) { _ in MainActor.assumeIsolated { action() } }
        timer.tolerance = tolerance
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }
}
