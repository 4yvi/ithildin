import Foundation

/// Events emitted by `MeetingDetector`.
public enum MeetingEvent: Equatable, Sendable {
    case callStarted
    case callEnded
}

/// Decides whether a video call is in progress from two raw signals:
/// the microphone is in use by some process, and a known call app is running.
/// Debounced: a call must look active for `startDelay` seconds before it is reported,
/// and look inactive for `endDelay` seconds before it is reported as ended.
public struct MeetingDetector: Sendable {
    /// May change while nothing is going on.
    public var startDelay: TimeInterval
    public let endDelay: TimeInterval
    public private(set) var inCall = false

    private var candidateSince: Date?
    private var idleSince: Date?

    public init(startDelay: TimeInterval = 3, endDelay: TimeInterval = 10) {
        self.startDelay = startDelay
        self.endDelay = endDelay
    }

    /// When to look again though nothing has happened. Nil: only a change matters.
    public var deadline: Date? {
        candidateSince?.addingTimeInterval(startDelay) ?? idleSince?.addingTimeInterval(endDelay)
    }

    /// Somebody knows for sure that a call is on.
    public mutating func begin() {
        inCall = true
        forget()
    }

    /// What has been seen so far was about something else.
    public mutating func forget() { (candidateSince, idleSince) = (nil, nil) }

    /// Feed the current signals; returns an event when the debounced state changes.
    public mutating func update(micActive: Bool, callAppRunning: Bool, now: Date) -> MeetingEvent? {
        let active = micActive && callAppRunning
        if active {
            idleSince = nil
            if inCall { return nil }
            let since = candidateSince ?? now
            candidateSince = since
            if now.timeIntervalSince(since) >= startDelay {
                inCall = true
                candidateSince = nil
                return .callStarted
            }
            return nil
        }
        candidateSince = nil
        guard inCall else { return nil }
        let since = idleSince ?? now
        idleSince = since
        if now.timeIntervalSince(since) >= endDelay {
            inCall = false
            idleSince = nil
            return .callEnded
        }
        return nil
    }
}
