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

    public init(processes: [AudioProcess] = [], runningApps: Set<String> = []) {
        self.processes = processes
        self.runningApps = runningApps
    }

    /// Whether the call of a program may still be heard, though the owner says nothing.
    public func plays(_ app: String) -> Bool { apps { $0.usesOutput }.contains(app) }

    /// A process of the system may outlive the program it has worked for.
    func apps(where isIncluded: (AudioProcess) -> Bool = { _ in true }) -> Set<String> {
        Set(processes.filter(isIncluded).compactMap(\.app)).intersection(runningApps)
    }
}

/// Follows a call from the outside. A silent microphone may mean that the owner has muted himself, so it is only a hint.
/// A program that has let go of the sound altogether is a fact.
public struct CallWatch: Sendable {
    public enum Event: Equatable, Sendable {
        case started(app: String)
        /// The microphone is not used any more.
        case quiet(app: String)
        /// The program has quit or has had nothing to do with sound for a minute.
        case gone(app: String)
    }

    public static let goneDelay: TimeInterval = 60
    /// A voice message or a dictation uses the microphone too, but not for so long.
    public static let offerDelay: TimeInterval = 20
    /// The program that is being recorded speaks again: there is nothing to doubt.
    public static let returnDelay: TimeInterval = 3

    /// The program of the call, until it is gone.
    public private(set) var app: String?
    public var isOn: Bool { detector.inCall }
    /// The program that is being recorded. As long as it can be seen, no other one takes its place.
    public var recorded: String?
    /// It uses the microphone, but not yet long enough for a call.
    public private(set) var candidate: String?
    private var detector = MeetingDetector(startDelay: offerDelay)
    private var missingSince: Date?

    public init() {}

    /// When to look again though nothing has changed. Nil: no timer is needed.
    public var deadline: Date? {
        [detector.deadline, missingSince?.addingTimeInterval(Self.goneDelay)].compactMap { $0 }.min()
    }

    /// The owner records: what the program does is a call, however short it has been so far.
    public mutating func beginNow() {
        guard !isOn, let candidate else { return }
        app = candidate
        self.candidate = nil
        missingSince = nil
        detector.begin()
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
            detector.startDelay = caller != nil && caller == recorded ? Self.returnDelay : Self.offerDelay
        }
        switch detector.update(micActive: caller != nil, callAppRunning: true, now: now) {
        case .callStarted:
            guard let caller else { break }
            app = caller
            candidate = nil
            missingSince = nil
            events.append(.started(app: caller))
        case .callEnded:
            if let app { events.append(.quiet(app: app)) }
        case nil: break
        }
        guard let app else { return events }
        if snapshot.apps().contains(app) {
            missingSince = nil
            return events
        }
        let since = missingSince ?? now
        missingSince = since
        if now.timeIntervalSince(since) >= Self.goneDelay {
            events.append(.gone(app: app))
            (self.app, missingSince) = (nil, nil)
        }
        return events
    }
}
