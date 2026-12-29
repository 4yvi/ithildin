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
        /// Whether there is a meeting is only being found out, because nobody has looked before. Comes right after `setOn`.
        case unsure
        /// Whether the processes of Claude Code are awake.
        case warm(Bool)
        /// The button of the microphone, or its key.
        case microphone
        /// It cannot be opened: there will be no question.
        case deaf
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
        /// The button was pressed again: the last words are on their way, `quiet` comes after them.
        var endsAt: Date?
    }

    static let afterMeeting = 10.0, pause = 1.2, longest = 30.0, lastPhrase = 3.0, unsure = 12.0

    public private(set) var isOn = false
    private var isWarm = false
    /// Switched on outside a meeting, so a meeting does not switch it off.
    private var isSticky = false
    private var isMeeting = false, isRecorded = false
    /// It seems over. The connection may only be lost for a moment, so nothing changes yet.
    private var overAt: Date?
    private var since: Date?, unsureUntil = Date.distantPast
    private var hearing: Hearing?
    private var listening = Listening.nothing

    public init() {}

    public mutating func take(_ input: Input, now: Date) -> [Effect] {
        var effects: [Effect] = []
        switch input {
        case .setOn(true): effects += turnOn(now: now)
        case .setOn(false): return turnOff()
        case .meeting(let isOn, let isRecorded):
            if isOn || !self.isOn {
                if isOn && self.isOn && !isMeeting && now < unsureUntil { isSticky = false }
                (isMeeting, self.isRecorded, overAt) = (isOn, isOn && isRecorded, nil)
            } else if isMeeting && overAt == nil {
                overAt = now.addingTimeInterval(Self.afterMeeting)
            }
        case .unsure: if !isMeeting { unsureUntil = now.addingTimeInterval(Self.unsure) }
        case .deaf: hearing = nil
        case .warm(let isWarm): self.isWarm = isOn && isWarm
        case .microphone: effects += press(now: now)
        case .typed(let text):
            let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { effects += turnOn(now: now) + [.ask(text)] }
        case .speech: hearing?.isSpeaking = true
        case .quiet:
            hearing?.isSpeaking = false
            if hearing?.endsAt != nil { effects += endHearing() }
        case .phrase(let text): hear(text, now: now)
        case .tick: break
        }
        if let overAt, overAt <= now {
            (isMeeting, isRecorded, self.overAt) = (false, false, nil)
            if !isSticky { return effects + turnOff() }
        }
        if let deadline = hearingDeadline, deadline <= now { effects += endHearing() }
        return effects + listen()
    }

    /// When `tick` is wanted.
    public var nextDeadline: Date? { [overAt, hearingDeadline].compactMap(\.self).min() }

    /// Since when the owner is asking.
    public var hearingSince: Date? { hearing?.began }
    public var onSince: Date? { since }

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
        (isOn, isWarm, isSticky, since, unsureUntil) = (true, false, !isMeeting, now, .distantPast)
        return [.start]
    }

    private mutating func turnOff() -> [Effect] {
        if !isOn { return [] }
        // A meeting that is over in a moment is over now.
        if overAt != nil { (isMeeting, isRecorded, overAt) = (false, false, nil) }
        (isOn, isWarm, since, hearing) = (false, false, nil, nil)
        return listen() + [.stop]
    }

    private mutating func press(now: Date) -> [Effect] {
        guard let heard = hearing else {
            hearing = Hearing(began: now)
            return turnOn(now: now)
        }
        if heard.endsAt != nil { return [] }
        // Even without a word so far: the helper is a moment behind the voice.
        hearing?.endsAt = now.addingTimeInterval(Self.lastPhrase)
        return [.flush]
    }

    private mutating func hear(_ text: String, now: Date) {
        guard var heard = hearing else { return }
        heard.text += (heard.text.isEmpty ? "" : " ") + text.trimmingCharacters(in: .whitespacesAndNewlines)
        (heard.heardAt, heard.isSpeaking) = (now, false)
        hearing = heard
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
        if hearing != nil && (wanted.me == nil || overAt != nil) { wanted.me = .own }
        if wanted == listening { return [] }
        listening = wanted
        return [.listen(wanted)]
    }
}
