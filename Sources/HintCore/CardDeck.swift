import Foundation

/// The cards on the screen and how long each of them stays. The oldest first.
public struct CardDeck: Equatable, Sendable {
    static let most = 8, pause = 4.0, repeatSeconds = 120.0, alike = 0.7

    public private(set) var cards: [HintCard] = []
    /// Seconds a card stays after its answer is written, 0 for as long as it is not closed. Holds for the next timers.
    public var life: Int
    private var count = 0
    private var asked: [(id: Int, stems: Set<String>, at: Date)] = []
    private var lastTurn = Date.distantPast

    public init(life: Int = HintSettings().lifeSeconds) { self.life = life }

    public static func == (one: CardDeck, other: CardDeck) -> Bool { one.cards == other.cards && one.life == other.life && one.count == other.count }

    public subscript(id: Int) -> HintCard? { cards.first { $0.id == id } }
    /// Something is still being looked for or written.
    public var isBusy: Bool { cards.contains { !Self.isFinished($0.status) } }

    // MARK: - New ones

    /// The card that has answered the same a moment ago. Its time begins anew, and no other one is needed.
    public mutating func repeated(_ question: String, now: Date) -> Int? {
        let stems = Set(Stemmer.terms(question))
        if stems.isEmpty { return nil }
        asked.removeAll { now.timeIntervalSince($0.at) > Self.repeatSeconds }
        let same = asked.last { Double($0.stems.intersection(stems).count) >= Self.alike * Double($0.stems.union(stems).count) }
        guard let same else { return nil }
        if let at = index(same.id), Self.isFinished(cards[at].status) { startTimer(at, now: now) }
        return same.id
    }

    /// When the next card of the meeting may come up: not more often than one in four seconds, and never later than four
    /// seconds from now. The place is taken by asking.
    public mutating func turn(now: Date) -> Date {
        let turn = min(max(now, lastTurn.addingTimeInterval(Self.pause)), now.addingTimeInterval(Self.pause))
        lastTurn = turn
        return turn
    }

    @discardableResult
    public mutating func add(_ question: String, isOwn: Bool, status: CardStatus = .waiting(.thinking), now: Date) -> Int {
        count += 1
        asked.append((count, Set(Stemmer.terms(question)), now))
        cards.append(HintCard(id: count, question: question, isOwn: isOwn, status: status))
        // What its owner has pinned stays, however many there are.
        if cards.count > Self.most, let old = cards.dropLast().firstIndex(where: { !$0.isPinned && !$0.isHovered }) { cards.remove(at: old) }
        return count
    }

    // MARK: - Their way

    public mutating func update(_ id: Int, body: CardBody? = nil, status: CardStatus, now: Date) {
        guard let at = index(id) else { return }
        if let body { cards[at].body = body }
        let wasFinished = Self.isFinished(cards[at].status)
        cards[at].status = status
        if !Self.isFinished(status) { cards[at].timer = .idle } else if !wasFinished { startTimer(at, now: now) }
    }

    public mutating func close(_ id: Int) { cards.removeAll { $0.id == id } }

    public mutating func pin(_ id: Int, _ isPinned: Bool, now: Date) {
        guard let at = index(id), cards[at].isPinned != isPinned else { return }
        cards[at].isPinned = isPinned
        if Self.isFinished(cards[at].status) { startTimer(at, now: now) }
    }

    /// The time stands while the pointer is over the card.
    public mutating func hover(_ id: Int, _ isOver: Bool, now: Date) {
        guard let at = index(id), cards[at].isHovered != isOver else { return }
        cards[at].isHovered = isOver
        switch cards[at].timer {
        case .running(let end) where isOver: cards[at].timer = .paused(left: max(end.timeIntervalSince(now), 0))
        case .paused(let left) where !isOver: cards[at].timer = .running(endsAt: now.addingTimeInterval(left))
        default: break
        }
    }

    /// Takes away those whose time is up and names them.
    public mutating func expire(now: Date) -> [Int] {
        let gone = cards.filter { if case .running(let end) = $0.timer { end <= now } else { false } }.map(\.id)
        cards.removeAll { gone.contains($0.id) }
        return gone
    }

    /// When to ask for that again.
    public var nextEnd: Date? {
        cards.compactMap { if case .running(let end) = $0.timer { end } else { nil } }.min()
    }

    /// The hints are switched off: whatever has no answer yet will not get one.
    public mutating func dropUnfinished() { cards.removeAll { !Self.isFinished($0.status) } }

    private func index(_ id: Int) -> Int? { cards.firstIndex { $0.id == id } }

    private mutating func startTimer(_ at: Int, now: Date) {
        if cards[at].isPinned || life <= 0 {
            cards[at].timer = .never
        } else if cards[at].isHovered {
            cards[at].timer = .paused(left: Double(life))
        } else {
            cards[at].timer = .running(endsAt: now.addingTimeInterval(Double(life)))
        }
    }

    private static func isFinished(_ status: CardStatus) -> Bool {
        switch status {
        case .waiting, .writing: false
        case .done, .none, .limit, .trouble: true
        }
    }
}
