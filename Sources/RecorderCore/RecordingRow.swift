import Foundation

/// A recorded meeting in a list.
public struct RecordingRow: Equatable, Sendable, Identifiable {
    public enum Stage: Equatable, Sendable {
        case waiting
        /// From 0 to 1.
        case transcribing(Double)
        case ready
        case failed(String)
    }

    public var id: String
    /// Nil for a call that was not in the calendar.
    public var title: String?
    public var eventID: String?
    public var startedAt: Date
    public var minutes: Int
    public var stage: Stage
    /// Why there is only a transcript. The summary can be tried again.
    public var summaryProblem: String?
    /// The texts there are. The transcript comes first, while the summary is still being written.
    public var hasTranscript, hasSummary: Bool

    public init(
        id: String, title: String?, eventID: String? = nil, startedAt: Date, minutes: Int, stage: Stage, summaryProblem: String? = nil,
        hasTranscript: Bool = false, hasSummary: Bool = false
    ) {
        self.id = id
        self.title = title
        self.eventID = eventID
        self.startedAt = startedAt
        self.minutes = minutes
        self.stage = stage
        self.summaryProblem = summaryProblem
        (self.hasTranscript, self.hasSummary) = (hasTranscript, hasSummary)
    }
}
