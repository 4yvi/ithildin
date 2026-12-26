import SoundCore

extension SoundAction {
    /// The states that are heard when they come up. An error is told by the services: it has more places than one state.
    static let ofStates: [StateID: SoundAction] = [
        .soon: .soon, .last: .last, .offer: .offer, .ready: .ready, .flag: .country
        // The state "the meeting has begun" goes here with `.begun`. Nothing else is needed for its sound.
    ]

    public init?(_ state: StateID) {
        guard let action = Self.ofStates[state] else { return nil }
        self = action
    }

    /// The more important one is heard when two come together.
    var order: Int {
        switch self {
        case .ask: StateID.ask.spec.order
        case .done: StateID.done.spec.order
        case .error: StateID.err.spec.order
        case .recording: StateID.offer.spec.order + 1
        default: Self.ofStates.first { $0.value == self }?.key.spec.order ?? 0
        }
    }
}

/// Something that is on and has a sound of its own.
public struct Occasion: Hashable, Sendable {
    public var action: SoundAction
    /// Not heard while this part is switched off.
    public var part: Part
    /// Whose it is: a session, a recording.
    public var subject: String
    /// Tells two in a row apart: a request, a moment. Nil: it only goes on.
    public var detail: String?

    public init(_ action: SoundAction, _ part: Part, of subject: String = "", detail: String? = nil) {
        (self.action, self.part, self.subject, self.detail) = (action, part, subject, detail)
    }
}

/// When to make a sound. Seconds are those of a clock that stands still while the Mac sleeps.
public struct SoundRules: Sendable {
    /// The same action is not heard more often.
    public static let pause = 5.0
    /// After the start and after sleep the services find what has been there before.
    public static let settling = 5.0

    private var known: Set<Occasion> = []
    private var quietUntil = 0.0
    private var heardAt: [SoundAction: Double] = [:]
    private var playing: (action: SoundAction, until: Double)?

    public init() {}

    /// What comes up from now on for so long is no news.
    public mutating func settle(at now: Double, for seconds: Double = settling) { quietUntil = max(quietUntil, now + seconds) }

    /// Everything that is on. Returns what is to be heard of what has not been there the last time. What comes up while
    /// nothing may be heard is not made up for later.
    public mutating func news(_ found: Set<Occasion>, isOnCall: Bool, settings: Settings, at now: Double) -> SoundAction? {
        let fresh = found.filter(isNew)
        known = found
        if now < quietUntil || fresh.isEmpty { return nil }
        let heard = fresh.filter { Self.isWanted($0, settings) && (!isOnCall || $0.action == .offer) }.map(\.action)
        guard let best = heard.filter({ mayPlay($0, settings, at: now) }).max(by: { $0.order < $1.order }) else { return nil }
        if let playing, now < playing.until, playing.action.order >= best.order { return nil }
        begin(best, settings, at: now)
        return best
    }

    /// The owner has pressed Record. That is no state to be found: it has to be over before the microphone is on.
    public mutating func recordingBegins(settings: Settings, at now: Double) -> Bool {
        guard mayPlay(.recording, settings, at: now) else { return false }
        begin(.recording, settings, at: now)
        return true
    }

    private func isNew(_ one: Occasion) -> Bool {
        if known.contains(one) { return false }
        // The same question, only it cannot be answered here any more.
        return one.detail != nil || !known.contains { $0.action == one.action && $0.subject == one.subject }
    }

    private static func isWanted(_ one: Occasion, _ settings: Settings) -> Bool {
        if one.part == .mirror && settings.isSyncPaused || one.part == .flag && !settings.tellsAboutCountry { return false }
        return settings.enabledParts.contains(one.part)
    }

    private func mayPlay(_ action: SoundAction, _ settings: Settings, at now: Double) -> Bool {
        settings.sounds.isHeard(action) && heardAt[action].map { now - $0 >= Self.pause } ?? true
    }

    private mutating func begin(_ action: SoundAction, _ settings: Settings, at now: Double) {
        heardAt[action] = now
        playing = (action, now + settings.sounds.pick(action).duration)
    }
}
