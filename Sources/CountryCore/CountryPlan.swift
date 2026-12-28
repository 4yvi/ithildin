import Foundation

/// What to ask next and what the answers mean. The address is asked for all the time, its country only when it is another
/// address. No network, no timers.
public struct CountryPlan: Sendable {
    public enum Question: Equatable, Sendable {
        /// Which address the connection comes from.
        case address
        case country(of: String)
        /// The address and its country at once, from the service of the countries.
        case own
    }

    public enum Answer: Equatable, Sendable {
        /// Nil for none.
        case address(String?)
        case country(of: String, ServiceAnswer)
        case own(ServiceAnswer)
    }

    private struct Place {
        var ip: String, code: String?, askedAt: Date
    }

    /// Checks without any answer until the network counts as gone.
    static let patience = 3
    static let cacheSize = 16
    /// An address without a country is asked about again after this time.
    static let secondThought = 60.0
    /// So many questions to the service of the countries in so many seconds, less than half of what it allows. Questions
    /// that were given up count too: they have been sent.
    static let most = 20, window = 60.0

    public private(set) var tracker = CountryTracker()
    /// The country has changed and nobody has seen it yet.
    public private(set) var isNews = false
    /// The service of the addresses did not answer the last time.
    public private(set) var isAddressSilent = false

    /// False for a source that knows only `own`. It is close at hand: no limits, and its first failure counts.
    private let asksAddress: Bool
    /// Seconds between two questions to the service of the countries, whatever they are.
    private let gap: TimeInterval
    /// Seconds between two of the kind `own`.
    private let ownGap: TimeInterval
    /// Checks in a row without any answer.
    private var failures = 0
    /// Checks in a row that only the service of the countries has answered.
    private var detours = 0
    /// The newest last.
    private var places: [Place] = []
    /// When the service of the countries was asked, the newest last.
    private var asked: [Date] = []
    private var ownAskedAt: Date?
    /// The service of the countries wants to be left alone.
    private var closed: (since: Date, seconds: TimeInterval)?

    public init(asksAddress: Bool = true, gap: TimeInterval = 0.5, ownGap: TimeInterval = 3) {
        self.asksAddress = asksAddress
        self.gap = gap
        self.ownGap = ownGap
    }

    /// The question a check begins with.
    public var first: Question { asksAddress ? .address : .own }

    /// Takes an answer. Returns the question that has to follow at once, nil when the check is over.
    public mutating func receive(_ answer: Answer, now: Date) -> Question? {
        switch answer {
        case .address(let ip?):
            (failures, detours, isAddressSilent) = (0, 0, false)
            return arrived(at: ip, now: now)
        case .address(nil):
            isAddressSilent = true
            // Without a question there is no answer to count: a full service says nothing about the network.
            if Self.isWithin(ownGap, of: ownAskedAt, now) || !mayAsk(now: now) { return nil }
            ownAskedAt = now
            return .own
        case .country(let ip, let answer):
            note(answer, now: now)
            if let found = answer.lookup, found.ip == ip {
                remember(found, now: now)
                take(found, now: now)
            } else {
                // The address is another one for certain, so the old country would be a lie.
                tracker.unsure()
            }
        case .own(let answer):
            note(answer, now: now)
            receiveOwn(answer, now: now)
        }
        return nil
    }

    private mutating func receiveOwn(_ answer: ServiceAnswer, now: Date) {
        guard let found = answer.lookup else {
            if answer.isBusy { return }
            failures += 1
            if failures >= (asksAddress ? Self.patience : 1) { tracker.lost() }
            return
        }
        failures = 0
        detours += 1
        // A VPN may lead to the two services by different ways. One missed answer must not look like a journey.
        if asksAddress && detours < Self.patience && tracker.wouldBeNews(found) { return }
        if asksAddress { remember(found, now: now) }
        take(found, now: now)
    }

    private mutating func arrived(at ip: String, now: Date) -> Question? {
        if case .known(_, ip, _, _) = tracker.state { return nil }
        if let place = places.first(where: { $0.ip == ip }), place.code != nil || Self.isWithin(Self.secondThought, of: place.askedAt, now) {
            take(IPLookup(ip: ip, countryCode: place.code), now: now)
            return nil
        }
        if mayAsk(now: now) { return .country(of: ip) }
        // The gap is short, but a limit may last, and the old country is not true any more.
        if isClosed(now: now) || asked.count >= Self.most { tracker.unsure() }
        return nil
    }

    private mutating func take(_ found: IPLookup, now: Date) {
        if tracker.found(found, now: now) { isNews = true }
    }

    private mutating func remember(_ found: IPLookup, now: Date) {
        places.removeAll { $0.ip == found.ip }
        places.append(Place(ip: found.ip, code: found.countryCode, askedAt: now))
        if places.count > Self.cacheSize { places.removeFirst() }
    }

    /// The way out is another one, or there is none. What was missed before does not count.
    public mutating func networkChanged(isOnline: Bool) {
        failures = 0
        if !isOnline { tracker.lost() }
    }

    public mutating func forgetNews() { isNews = false }

    // MARK: - The limit

    private mutating func note(_ answer: ServiceAnswer, now: Date) {
        if let seconds = answer.wait { closed = (now, seconds) }
    }

    /// True writes the question down.
    private mutating func mayAsk(now: Date) -> Bool {
        asked.removeAll { !Self.isWithin(Self.window, of: $0, now) }
        if isClosed(now: now) || asked.count >= Self.most || Self.isWithin(gap, of: asked.last, now) { return false }
        asked.append(now)
        return true
    }

    private func isClosed(now: Date) -> Bool {
        guard let closed else { return false }
        return Self.isWithin(closed.seconds, of: closed.since, now)
    }

    /// A moment that is still to come was written down before the clock was put back, and holds nothing up.
    private static func isWithin(_ seconds: TimeInterval, of moment: Date?, _ now: Date) -> Bool {
        guard let moment else { return false }
        let passed = now.timeIntervalSince(moment)
        return passed >= 0 && passed < seconds
    }
}
