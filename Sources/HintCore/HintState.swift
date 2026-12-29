import Foundation

public enum HintPhase: Equatable, Sendable { case off, starting, ready, meeting(isRecorded: Bool), hearing }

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

    public init(phase: HintPhase = .off, trouble: HintTrouble? = nil, isBusy: Bool = false, heard: String = "", since: Date? = nil) {
        self.phase = phase
        self.trouble = trouble
        self.isBusy = isBusy
        self.heard = heard
        self.since = since
    }

    public var isOn: Bool { phase != .off }
}
