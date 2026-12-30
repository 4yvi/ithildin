import Foundation

public struct CardBody: Equatable, Sendable {
    public var lead = ""
    /// Up to four.
    public var points: [String] = []
    public var example = ""
    /// Ready to show: "TASKS.md, 26 December".
    public var source = ""

    public init(lead: String = "", points: [String] = [], example: String = "", source: String = "") {
        self.lead = lead
        self.points = points
        self.example = example
        self.source = source
    }

    public var isEmpty: Bool { lead.isEmpty && points.isEmpty && example.isEmpty }
}

public enum Wait: Equatable, Sendable { case starting, thinking, searching(String), deeper }

public enum CardStatus: Equatable, Sendable {
    case waiting(Wait), writing, done
    /// Nothing in the notes answers it. The body may hold the closest thing found.
    case none
    case limit(until: Date?)
    case trouble(HintTrouble)
}

/// Runs only after the answer is written. Stands while the pointer is over the card.
public enum CardTimer: Equatable, Sendable { case idle, running(endsAt: Date), paused(left: Double), never }

public struct HintCard: Identifiable, Equatable, Sendable {
    public var id: Int
    public var question: String
    /// The owner asked it himself.
    public var isOwn: Bool
    /// Nobody has asked: `question` is the subject of the talk it is about.
    public var isTopic: Bool
    public var body: CardBody
    public var status: CardStatus
    public var timer: CardTimer
    public var isPinned: Bool
    public var isHovered: Bool

    public init(id: Int, question: String, isOwn: Bool = false, isTopic: Bool = false, body: CardBody = CardBody(), status: CardStatus = .waiting(.thinking),
                timer: CardTimer = .idle, isPinned: Bool = false, isHovered: Bool = false) {
        self.id = id
        self.question = question
        self.isOwn = isOwn
        self.isTopic = isTopic
        self.body = body
        self.status = status
        self.timer = timer
        self.isPinned = isPinned
        self.isHovered = isHovered
    }
}
