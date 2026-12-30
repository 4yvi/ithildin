import Foundation

/// A process that has something to do with sound.
public struct AudioProcess: Equatable, Sendable {
    public var bundleID: String?
    /// Of the program that has started it. Some helpers have no identifier of their own.
    public var parentBundleID: String?
    /// It is taking sound from a microphone right now.
    public var usesInput: Bool
    /// It is playing something, be it silence.
    public var usesOutput: Bool

    public init(bundleID: String?, parentBundleID: String? = nil, usesInput: Bool, usesOutput: Bool = false) {
        self.usesOutput = usesOutput
        self.bundleID = bundleID
        self.parentBundleID = parentBundleID
        self.usesInput = usesInput
    }

    var app: String? { CallApps.app(ofProcess: bundleID) ?? CallApps.app(ofProcess: parentBundleID) }
}

/// What can be seen from outside, without any permission.
public struct AudioSnapshot: Equatable, Sendable {
    /// Without this app.
    public var processes: [AudioProcess]
    /// Bundle identifiers of the running programs.
    public var runningApps: Set<String>
    /// What the Mac plays is surely not heard in the room.
    public var isOnHeadphones: Bool

    public init(processes: [AudioProcess] = [], runningApps: Set<String> = [], isOnHeadphones: Bool = false) {
        self.isOnHeadphones = isOnHeadphones
        self.processes = processes
        self.runningApps = runningApps
    }

    /// Whether a program, one for calls or not, takes sound from a microphone.
    public var isMicrophoneTaken: Bool { processes.contains { $0.usesInput && !Self.attendants.contains($0.bundleID?.lowercased() ?? "") } }

    /// "Hey Siri". It goes along with whoever has opened the microphone, us too, so it is no sign of somebody else.
    private static let attendants: Set = ["com.apple.corespeech", "com.apple.corespeechd"]

    /// Whether the call of a program may still be heard, though the owner says nothing.
    public func plays(_ app: String) -> Bool { apps { $0.usesOutput }.contains(app) }

    /// Whether a program takes sound from a microphone.
    public func listens(_ app: String) -> Bool { apps { $0.usesInput }.contains(app) }

    /// A process of the system may outlive the program it has worked for.
    func apps(where isIncluded: (AudioProcess) -> Bool = { _ in true }) -> Set<String> {
        Set(processes.filter(isIncluded).compactMap(\.app)).intersection(runningApps)
    }
}

/// Follows a call from the outside. A program lets go of the microphone when its owner mutes himself too, so that is only a
/// hint. One that plays nothing either has most likely ended its call.
public struct CallWatch: Sendable {
    public enum Event: Equatable, Sendable {
        case started(app: String)
        /// The microphone is not used any more.
        case quiet(app: String)
        /// It does not play anything either.
        case letGo(app: String)
        /// After that it takes or plays sound again.
        case back(app: String)
        /// The program has quit or has had nothing to do with sound for a minute.
        case gone(app: String)
    }

    public static let goneDelay: TimeInterval = 60
    /// A call uses the microphone and plays something.
    public static let offerDelay: TimeInterval = 3
    /// A voice message or a dictation only uses the microphone, but seldom for so long.
    public static let microphoneOnlyDelay: TimeInterval = 10
    /// Long enough for a change of the headphones to go by in most cases.
    public static let endDelay: TimeInterval = 2
    /// The program that is being recorded speaks again: there is nothing to doubt.
    public static let returnDelay: TimeInterval = 3

    /// The program of the call, until it is gone.
    public private(set) var app: String?
    public var isOn: Bool { detector.inCall }
    /// The program that is being recorded. As long as it can be seen, no other one takes its place.
    public var recorded: String?
    /// It uses the microphone, but not yet long enough for a call.
    public private(set) var candidate: String?
    /// The program of the call neither takes nor plays sound.
    public private(set) var hasLetGo = false
    /// For how long the microphone was used before it fell silent.
    public var lasted: TimeInterval { detector.lasted }
    private var detector = MeetingDetector(startDelay: microphoneOnlyDelay, endDelay: endDelay)
    private var missingSince: Date?
    /// Neither takes nor plays sound since then.
    private var unusedSince: Date?

    public init() {}

    /// When to look again though nothing has changed. Nil: no timer is needed.
    public var deadline: Date? {
        let letsGoAt = hasLetGo ? nil : unusedSince?.addingTimeInterval(Self.endDelay)
        return [detector.deadline, letsGoAt, missingSince?.addingTimeInterval(Self.goneDelay)].compactMap { $0 }.min()
    }

    /// The owner records: what the program does is a call, however short it has been so far.
    public mutating func beginNow() {
        guard !isOn, let candidate else { return }
        follow(candidate)
        detector.begin()
    }

    private mutating func follow(_ app: String) {
        self.app = app
        (candidate, missingSince, unusedSince, hasLetGo) = (nil, nil, nil, false)
    }

    private func startDelay(for caller: String?, in snapshot: AudioSnapshot) -> TimeInterval {
        guard let caller else { return Self.microphoneOnlyDelay }
        if caller == recorded { return Self.returnDelay }
        return snapshot.plays(caller) ? Self.offerDelay : Self.microphoneOnlyDelay
    }

    /// Whose microphone counts. During a call only its own program, another one is another call.
    private func caller(in snapshot: AudioSnapshot) -> String? {
        let speaking = snapshot.apps { $0.usesInput }
        let own = isOn ? app : recorded.flatMap { snapshot.apps().contains($0) ? $0 : nil }
        if isOn || own != nil { return own.flatMap { speaking.contains($0) ? $0 : nil } }
        return candidate.flatMap { speaking.contains($0) ? $0 : nil } ?? speaking.min()
    }

    public mutating func update(_ snapshot: AudioSnapshot, now: Date) -> [Event] {
        var events: [Event] = []
        let caller = caller(in: snapshot)
        if !isOn {
            if caller != candidate { detector.forget() }
            candidate = caller
            detector.startDelay = startDelay(for: caller, in: snapshot)
        }
        switch detector.update(micActive: caller != nil, callAppRunning: true, now: now) {
        case .callStarted:
            guard let caller else { break }
            follow(caller)
            events.append(.started(app: caller))
        case .callEnded:
            if let app { events.append(.quiet(app: app)) }
        case nil: break
        }
        guard let app else { return events }
        if let event = use(of: app, in: snapshot, now: now) { events.append(event) }
        if snapshot.apps().contains(app) {
            missingSince = nil
            return events
        }
        let since = missingSince ?? now
        missingSince = since
        if now.timeIntervalSince(since) >= Self.goneDelay {
            events.append(.gone(app: app))
            (self.app, missingSince, unusedSince, hasLetGo) = (nil, nil, nil, false)
        }
        return events
    }

    /// Whether the program still has anything to do with sound, be it the microphone or the other side.
    private mutating func use(of app: String, in snapshot: AudioSnapshot, now: Date) -> Event? {
        if snapshot.apps(where: { $0.usesInput || $0.usesOutput }).contains(app) {
            defer { (unusedSince, hasLetGo) = (nil, false) }
            return hasLetGo ? .back(app: app) : nil
        }
        let since = unusedSince ?? now
        unusedSince = since
        if hasLetGo || isOn || now.timeIntervalSince(since) < Self.endDelay { return nil }
        hasLetGo = true
        return .letGo(app: app)
    }
}
