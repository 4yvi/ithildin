import Foundation

/// How often and how fast to try again what has broken in the middle of a recording. Times are seconds of any clock that
/// only runs forward.
public struct RetryPlan: Equatable, Sendable {
    /// After so long without trouble the next trouble is a new one.
    static let calm: TimeInterval = 60

    private let limit: Int?, longest: TimeInterval
    /// Tries in a row that have brought nothing for long.
    public private(set) var failures = 0
    private var worksSince: TimeInterval?

    /// `limit`: nil for ever.
    public init(limit: Int?, longest: TimeInterval = 30) {
        self.limit = limit
        self.longest = longest
    }

    /// May be said again and again: only the first time after a trouble counts.
    public mutating func works(at time: TimeInterval) { worksSince = worksSince ?? time }

    /// Seconds until the next try. Nil: there is no use.
    public mutating func pause(at time: TimeInterval) -> TimeInterval? {
        if let worksSince, time - worksSince >= Self.calm { failures = 0 }
        worksSince = nil
        if let limit, failures >= limit { return nil }
        failures += 1
        return min(longest, pow(2, Double(min(failures, 10) - 1)))
    }

    /// Something has changed, it may work now.
    public mutating func reset() { (failures, worksSince) = (0, nil) }
}
