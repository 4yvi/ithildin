import Foundation

/// When the hints are on, what they listen to, and the owner's own question from the first word to the last. Pure: an input
/// goes in, effects come out.
public struct HintMachine: Sendable {
    /// Where the sound of one side comes from.
    public enum Source: Equatable, Sendable {
        /// A copy of what the recorder writes.
        case recording
        /// Our own ear, open only for the hints.
        case own
    }

    public struct Listening: Equatable, Sendable {
        public var others: Source?
        public var me: Source?

        public init(others: Source? = nil, me: Source? = nil) {
            self.others = others
            self.me = me
        }

        public static let nothing = Listening()
    }

    public enum Input: Equatable, Sendable {
        case setOn(Bool)
        case meeting(isOn: Bool, isRecorded: Bool)
        /// Whether the processes of Claude Code are awake.
        case warm(Bool)
        /// The button of the microphone, or its key.
        case microphone
        case typed(String)
        /// The owner speaks, stops without a word, has said something. Ignored while he is not asking.
        case speech
        case quiet
        case phrase(String)
        /// Time has passed, see `nextDeadline`.
        case tick
    }

    public enum Effect: Equatable, Sendable {
        case start
        /// Everything ends: processes, notes, listening, cards that wait.
        case stop
        /// Always the whole of it, and only when it changes.
        case listen(Listening)
        /// The speech helper is to finish the owner's phrase now.
        case flush
        case ask(String)
    }

    private struct Hearing: Equatable {
        var began: Date
        var text = ""
        var isSpeaking = false
        /// When the last phrase came.
        var heardAt: Date?
        /// The button was pressed again: the last phrase is still on its way.
        var endsAt: Date?
    }

    static let afterMeeting = 10.0, pause = 1.2, longest = 30.0, lastPhrase = 3.0

    public private(set) var isOn = false
    private var isWarm = false
    /// Switched on outside a meeting, so a meeting does not switch it off.
    private var isSticky = false
    private var isMeeting = false, isRecorded = false
    private var offAt: Date?, since: Date?
    private var hearing: Hearing?
    private var listening = Listening.nothing

    public init() {}

    public mutating func take(_ input: Input, now: Date) -> [Effect] {
        var effects: [Effect] = []
        switch input {
        case .setOn(true): effects += turnOn(now: now)
        case .setOn(false): return turnOff()
        case .meeting(let isOn, let isRecorded):
            if self.isOn && isMeeting && !isOn && !isSticky { offAt = now.addingTimeInterval(Self.afterMeeting) }
            if isOn { offAt = nil }
            (isMeeting, self.isRecorded) = (isOn, isOn && isRecorded)
        case .warm(let isWarm): self.isWarm = isOn && isWarm
        case .microphone: effects += press(now: now)
        case .typed(let text):
            let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { effects += turnOn(now: now) + [.ask(text)] }
        case .speech: hearing?.isSpeaking = true
        case .quiet:
            hearing?.isSpeaking = false
            if hearing?.endsAt != nil { effects += endHearing() }
        case .phrase(let text): effects += hear(text, now: now)
        case .tick: break
        }
        if let offAt, offAt <= now { return effects + turnOff() }
        if let deadline = hearingDeadline, deadline <= now { effects += endHearing() }
        return effects + listen()
    }

    /// When `tick` is wanted.
    public var nextDeadline: Date? { [offAt, hearingDeadline].compactMap(\.self).min() }

    public var phase: HintPhase {
        if !isOn { return .off }
        if hearing != nil { return .hearing }
        if !isWarm { return .starting }
        return isMeeting ? .meeting(isRecorded: isRecorded) : .ready
    }

    public func state(trouble: HintTrouble? = nil, isBusy: Bool = false) -> HintState {
        HintState(phase: phase, trouble: trouble, isBusy: isBusy, heard: hearing?.text ?? "", since: since)
    }

    private var hearingDeadline: Date? {
        guard let hearing else { return nil }
        if let endsAt = hearing.endsAt { return endsAt }
        let last = hearing.began.addingTimeInterval(Self.longest)
        guard let heardAt = hearing.heardAt, !hearing.isSpeaking else { return last }
        return min(heardAt.addingTimeInterval(Self.pause), last)
    }

    private mutating func turnOn(now: Date) -> [Effect] {
        if isOn { return [] }
        (isOn, isWarm, isSticky, since, offAt) = (true, false, !isMeeting, now, nil)
        return [.start]
    }

    private mutating func turnOff() -> [Effect] {
        if !isOn { return [] }
        (isOn, isWarm, since, offAt, hearing) = (false, false, nil, nil, nil)
        return listen() + [.stop]
    }

    private mutating func press(now: Date) -> [Effect] {
        guard let heard = hearing else {
            hearing = Hearing(began: now)
            return turnOn(now: now)
        }
        if heard.endsAt != nil { return [] }
        // Without a word and without a voice there is nothing to wait for.
        if heard.isSpeaking || !heard.text.isEmpty { hearing?.endsAt = now.addingTimeInterval(Self.lastPhrase) } else { hearing = nil }
        return [.flush]
    }

    private mutating func hear(_ text: String, now: Date) -> [Effect] {
        guard var heard = hearing else { return [] }
        heard.text += (heard.text.isEmpty ? "" : " ") + text.trimmingCharacters(in: .whitespacesAndNewlines)
        (heard.heardAt, heard.isSpeaking) = (now, false)
        hearing = heard
        return heard.endsAt == nil ? [] : endHearing()
    }

    private mutating func endHearing() -> [Effect] {
        defer { hearing = nil }
        guard let text = hearing?.text, !text.isEmpty else { return [] }
        return [.ask(text)]
    }

    private mutating func listen() -> [Effect] {
        var wanted = Listening.nothing
        if isOn && isMeeting { wanted = isRecorded ? Listening(others: .recording, me: .recording) : Listening(others: .own) }
        // Without a recording the microphone is open for his question only.
        if hearing != nil && wanted.me == nil { wanted.me = .own }
        if wanted == listening { return [] }
        listening = wanted
        return [.listen(wanted)]
    }
}
