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
        /// Outside a meeting: the microphone, and whoever speaks near it. That goes the way of the others of a call, because
        /// only their side is listened to by TinyASR and answered in one go.
        case room
        /// The microphone of the owner during a work call without a recording. It stays open after a question he asks by voice.
        case aside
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
        /// Whether another program takes sound from a microphone. Nil: nobody knows yet.
        case others(useMicrophone: Bool?)
        /// It is a work meeting whose topics are followed. Then the owner is listened to as well.
        case followsTalk(Bool)
        /// Whether the program of the call takes sound from the microphone.
        case callMicrophone(isOpen: Bool)
        /// Whether the owner wants to be listened to in this call.
        case hearOwner(Bool)
        /// The button of the microphone, or its key: a question in a meeting, otherwise it goes off and on.
        case microphone
        /// It cannot be opened: there will be no question, and nobody listens to the room until something has changed.
        case deaf
        /// It may work now.
        case microphoneBack
        /// What the microphone tells of itself while it listens to the room. Nil: it hears.
        case room(RoomSilence?)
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
        /// Another program has begun to use the microphone, a moment before that was noticed: what the room has just asked was
        /// for that program. Comes before `listen`.
        case forgetTheLast
        /// The owner has agreed to listen with Bluetooth headphones, until the hints go off.
        case useHeadphones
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
    /// How long the answer to a question may take that was asked while the meeting ended.
    static let answering = 30.0
    /// After another program has let go of the microphone. Between two sentences of a dictation nobody needs to listen.
    static let afterOthers = 1.0
    /// How long to wait for the system to tell whether another program uses the microphone.
    static let unknown = 5.0

    public private(set) var isOn = false
    private var isWarm = false
    /// Switched on outside a meeting, so a meeting does not switch it off.
    private var isSticky = false
    private var isMeeting = false, isRecorded = false
    /// It seems over. The connection may only be lost for a moment, so nothing changes yet.
    private var overAt: Date?
    private var since: Date?, unsureUntil = Date.distantPast
    private var hearing: Hearing?
    /// The owner has switched the microphone off, or it does not work. Both are about the time outside of meetings.
    private var isMuted = false, isDeaf = false
    private var othersUseMicrophone: Bool?, freeAt = Date.distantPast, unknownUntil = Date.distantPast
    private var silence: RoomSilence?
    /// All about the owner's own microphone in a call. `isOwnerMuted` ends with the call.
    private var followsTalk = false, callUsesMicrophone = false, isOwnerMuted = false, isOwnerDeaf = false
    private var listening = Listening.nothing

    public init() {}

    public mutating func take(_ input: Input, now: Date) -> [Effect] {
        var effects: [Effect] = []
        switch input {
        case .setOn(true): effects += turnOn(now: now)
        case .setOn(false): return turnOff()
        case .meeting(let isOn, let isRecorded):
            if isOn || !self.isOn {
                if isOn && !isMeeting { (isDeaf, isOwnerMuted, isOwnerDeaf) = (false, false, false) }
                if isOn && self.isOn && !isMeeting && now < unsureUntil { isSticky = false }
                (isMeeting, self.isRecorded, overAt) = (isOn, isOn && isRecorded, nil)
            } else if isMeeting && overAt == nil {
                overAt = now.addingTimeInterval(Self.afterMeeting)
            }
        case .unsure: if !isMeeting { unsureUntil = now.addingTimeInterval(Self.unsure) }
        case .others(let useMicrophone):
            if othersUseMicrophone == true && useMicrophone != true { freeAt = now.addingTimeInterval(Self.afterOthers) }
            if useMicrophone == nil && othersUseMicrophone != nil { unknownUntil = now.addingTimeInterval(Self.unknown) }
            if useMicrophone == true && listening.others == .room { effects.append(.forgetTheLast) }
            othersUseMicrophone = useMicrophone
        case .deaf:
            let isAsking = hearing != nil
            hearing = nil
            if listening.me == .aside { isOwnerDeaf = true } else if !isAsking { isDeaf = true }
        case .microphoneBack: (isDeaf, isOwnerDeaf) = (false, false)
        case .followsTalk(let follows): followsTalk = follows
        case .callMicrophone(let isOpen):
            if isOpen != callUsesMicrophone { isOwnerDeaf = false }
            callUsesMicrophone = isOpen
        case .hearOwner(let isWanted): (isOwnerMuted, isOwnerDeaf) = (!isWanted, false)
        case .room(let silence): if listening.others == .room { self.silence = silence }
        case .warm(let isWarm): self.isWarm = isOn && isWarm
        case .microphone: effects += press(now: now)
        case .typed(let text):
            let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { effects += turnOn(now: now) + [.ask(text)] }
        case .speech: hearing?.isSpeaking = true
        case .quiet:
            hearing?.isSpeaking = false
            if hearing?.endsAt != nil { effects += endHearing(now: now) }
        case .phrase(let text): hear(text, now: now)
        case .tick: break
        }
        if let deadline = hearingDeadline, deadline <= now { effects += endHearing(now: now) }
        if let overAt, overAt <= now {
            if !isSticky, hearing?.isSpeaking == true || hearing?.text.isEmpty == false {
                // He is in the middle of a question.
                self.overAt = hearingDeadline
            } else {
                (isMeeting, isRecorded, self.overAt) = (false, false, nil)
                if !isSticky { return effects + turnOff() }
            }
        }
        return effects + listen(now: now)
    }

    /// When `tick` is wanted.
    public var nextDeadline: Date? {
        let opensAt = wantsRoom && listening.others != .room ? roomOpensAt : nil
        return [overAt, hearingDeadline, opensAt].compactMap(\.self).min()
    }

    /// Outside a meeting it listens to whoever speaks near the Mac, unless another program needs the microphone.
    public var wantsRoom: Bool { isOn && !isMeeting && hearing == nil && !isMuted && !isDeaf }
    /// The microphone is wanted for the talk of a call, now or as soon as the program of the call uses it too.
    public var wantsOwner: Bool { isOn && isMeeting && !isRecorded && followsTalk && !isOwnerMuted }
    public var isInMeeting: Bool { isMeeting }
    public var hearsRoom: Bool { listening.others == .room && silence == nil }

    /// Nil as long as another program uses the microphone.
    private var roomOpensAt: Date? {
        switch othersUseMicrophone {
        case true: nil
        case false: freeAt
        case nil: max(freeAt, unknownUntil)
        }
    }

    /// Since when the owner is asking.
    public var hearingSince: Date? { hearing?.began }
    public var onSince: Date? { since }

    public var phase: HintPhase {
        if !isOn { return .off }
        if hearing != nil { return .hearing }
        if !isWarm { return .starting }
        if isMeeting { return .meeting(isRecorded: isRecorded) }
        if listening.others == .room { return silence.map { $0 == .headphones ? .headphones : .resting } ?? .room }
        return !wantsRoom ? .ready : othersUseMicrophone == nil ? .checking : .paused
    }

    private var button: HintMicrophone {
        if hearing != nil { return .finish }
        if isMeeting { return .ask }
        return isMuted || isDeaf || !isOn || silence == .headphones ? .listen : .mute
    }

    public func state(trouble: HintTrouble? = nil, isBusy: Bool = false) -> HintState {
        HintState(phase: phase, trouble: trouble, isBusy: isBusy, heard: hearing?.text ?? "", since: since, microphone: button, hearsRoom: hearsRoom, owner: owner)
    }

    private var owner: HintOwner {
        if !isOn || !isMeeting || isRecorded || !followsTalk { return .apart }
        return isOwnerMuted ? .muted : listening.me == .aside ? .heard : .waiting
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
        (isMuted, isDeaf) = (false, false)
        if othersUseMicrophone == nil { unknownUntil = now.addingTimeInterval(Self.unknown) }
        return [.start]
    }

    private mutating func turnOff() -> [Effect] {
        if !isOn { return [] }
        // A meeting that is over in a moment is over now.
        if overAt != nil { (isMeeting, isRecorded, overAt) = (false, false, nil) }
        (isOn, isWarm, since, hearing) = (false, false, nil, nil)
        return listen(now: .distantPast) + [.stop]
    }

    private mutating func press(now: Date) -> [Effect] {
        guard let heard = hearing else {
            if !isMeeting {
                if !isOn { return turnOn(now: now) }
                if silence == .headphones {
                    silence = nil
                    return [.useHeadphones]
                }
                if isMuted || isDeaf { (isMuted, isDeaf) = (false, false) } else { isMuted = true }
                return []
            }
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

    private mutating func endHearing(now: Date) -> [Effect] {
        defer { hearing = nil }
        guard let text = hearing?.text, !text.isEmpty else { return [] }
        // Switched off with the meeting, the hints would take its answer with them.
        if !isSticky, let overAt { self.overAt = max(overAt, now.addingTimeInterval(Self.answering)) }
        return [.ask(text)]
    }

    private mutating func listen(now: Date) -> [Effect] {
        var wanted = Listening.nothing
        if wantsRoom, let opensAt = roomOpensAt, opensAt <= now || othersUseMicrophone == nil && listening.others == .room { wanted.others = .room }
        if isOn && isMeeting {
            wanted = isRecorded ? Listening(others: .recording, me: .recording) : Listening(others: .own)
            if wantsOwner && callUsesMicrophone && !isOwnerDeaf { wanted.me = .aside }
        }
        // In a call without a recording that is not followed the microphone is open for his question only.
        if hearing != nil && (wanted.me == nil || wanted.me == .recording && overAt != nil) { wanted.me = .own }
        if wanted == listening { return [] }
        if wanted.others != .room { silence = nil }
        listening = wanted
        return [.listen(wanted)]
    }
}
