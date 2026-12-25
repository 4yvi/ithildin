import Foundation

/// What the meeting recorder is doing.
public enum RecorderPhase: Equatable, Sendable {
    case standby(reason: String)
    case noPermission(kind: String)
    case idle, inCall, offering
    case recording(since: Date)
    case askingStop(since: Date)
}
