import Foundation

/// A process that has something to do with sound.
public struct AudioProcess: Equatable, Sendable {
    public var bundleID: String?
    /// Of the program that has started it. Some helpers have no identifier of their own.
    public var parentBundleID: String?
    /// It is taking sound from a microphone right now.
    public var usesInput: Bool

    public init(bundleID: String?, parentBundleID: String? = nil, usesInput: Bool) {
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

    /// The program of the call, until it is gone.
    public private(set) var app: String?
    public var isOn: Bool { detector.inCall }
    private var detector = MeetingDetector()
    private var missingSince: Date?

    public init() {}

    /// When to look again though nothing has changed. Nil: no timer is needed.
    public var deadline: Date? {
        [detector.deadline, missingSince?.addingTimeInterval(Self.goneDelay)].compactMap { $0 }.min()
    }

    public mutating func update(_ snapshot: AudioSnapshot, now: Date) -> [Event] {
        var events: [Event] = []
        let speaking = snapshot.apps { $0.usesInput }
        // During a call only its own program counts, another one is another call.
        let caller = isOn ? app.flatMap { speaking.contains($0) ? $0 : nil } : speaking.min()
        switch detector.update(micActive: caller != nil, callAppRunning: true, now: now) {
        case .callStarted:
            guard let caller else { break }
            app = caller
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
            self = CallWatch()
        }
        return events
    }
}
