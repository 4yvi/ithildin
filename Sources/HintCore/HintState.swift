import Foundation

public enum HintPhase: Equatable, Sendable {
    case off, starting
    /// Outside a meeting, with the microphone off.
    case ready
    /// Outside a meeting, listening to whoever speaks near the Mac.
    case room
    /// It would, but another program uses the microphone.
    case paused
    /// Whether another program uses it is not known yet.
    case checking
    /// It would, but does not, see `RoomSilence`.
    case headphones, resting
    case meeting(isRecorded: Bool)
    /// The owner asks his question in a meeting.
    case hearing
}

/// Why nothing is heard outside a meeting although nobody else needs the microphone.
public enum RoomSilence: Equatable, Sendable {
    /// Only Bluetooth headphones could listen, and their sound would suffer. The owner has to say so.
    case headphones
    /// It was opened too often in a short time. It goes on by itself.
    case resting
}

/// What the button of the microphone does now.
public enum HintMicrophone: Equatable, Sendable { case ask, finish, listen, mute }

/// In a work call without a recording: whether what the owner says is listened to, so that the topics of the talk are understood.
public enum HintOwner: Equatable, Sendable {
    /// Not such a call.
    case apart
    case heard
    /// The program of the call has let go of the microphone, so it is closed here too.
    case waiting
    /// He has switched it off for this call.
    case muted
}

public enum HintTrouble: Equatable, Sendable {
    case noClaude, oldClaude, needsLogin, limit(until: Date?)
    /// Claude gave no answer in time.
    case silent
    /// The speech model is missing; percent while it is on its way.
    case noSpeechModel(percent: Int?)
    case needsMicrophone, needsCallAudio
    /// The speech helper has broken down twice, the sound of the call has gone, the owner has ended it in the menu of the system.
    /// Switching the hints on anew helps.
    case speechIsBroken, callIsLost, callEndedByOwner
}

public struct HintState: Equatable, Sendable {
    public var phase: HintPhase
    public var trouble: HintTrouble?
    /// A card is still without its answer.
    public var isBusy: Bool
    /// What was heard of the owner's own question so far.
    public var heard: String
    public var since: Date?
    public var microphone: HintMicrophone
    /// The microphone is open outside a meeting. Also while Claude Code is still starting.
    public var hearsRoom: Bool
    public var owner: HintOwner

    public init(
        phase: HintPhase = .off, trouble: HintTrouble? = nil, isBusy: Bool = false, heard: String = "", since: Date? = nil,
        microphone: HintMicrophone = .listen, hearsRoom: Bool = false, owner: HintOwner = .apart
    ) {
        self.phase = phase
        self.trouble = trouble
        self.isBusy = isBusy
        self.heard = heard
        self.since = since
        self.microphone = microphone
        self.hearsRoom = hearsRoom
        self.owner = owner
    }

    public var isOn: Bool { phase != .off }
}
