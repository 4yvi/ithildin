import Foundation

/// Remembers the country through failures, so that a lost network never looks like a journey.
public struct CountryTracker: Equatable, Sendable {
    public private(set) var state = CountryState.unknown
    private var code: String?
    private var previous: String?
    private var changedAt: Date?

    public init() {}

    /// True when the country is another one than the last known. The first one is no news.
    @discardableResult
    public mutating func found(_ lookup: IPLookup, now: Date) -> Bool {
        guard let new = lookup.countryCode else {
            state = .unknown
            return false
        }
        let isNews = code != nil && code != new
        if isNews { (previous, changedAt) = (code, now) }
        code = new
        state = .known(code: new, ip: lookup.ip, previous: previous, changedAt: changedAt)
        return isNews
    }

    public mutating func lost() { state = .offline }
}
