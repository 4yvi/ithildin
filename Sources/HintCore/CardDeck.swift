import Foundation

/// The cards on the screen and how long each of them stays. The oldest first.
public struct CardDeck: Equatable, Sendable {
    static let most = 8, pause = 1.5, repeatSeconds = 120.0, alike = 0.7

    public private(set) var cards: [HintCard] = []
    /// Seconds a card stays after its answer is written, 0 for as long as it is not closed. Holds for the next timers.
    public var life: Int
    private var count = 0
    private var asked: [(id: Int, stems: Set<String>, wantsMore: Bool, at: Date)] = []
    /// The owner has closed them. For as long as they are remembered he does not want them again.
    private var closed: Set<Int> = []
    /// They have a number, but are not on the screen yet.
    private var expected: Set<Int> = []
    private var lastTurn = Date.distantPast

    public init(life: Int = HintSettings().lifeSeconds) { self.life = life }

    public static func == (one: CardDeck, other: CardDeck) -> Bool { one.cards == other.cards && one.life == other.life && one.count == other.count }

    public subscript(id: Int) -> HintCard? { cards.first { $0.id == id } }
    /// Something is still being looked for or written.
    public var isBusy: Bool { cards.contains { !Self.isFinished($0.status) } }

    // MARK: - New ones

    /// The card on the screen that has answered the same a moment ago, or is about to. Its time begins anew, and no other one
    /// is needed. Or one he has closed, unless he asks himself.
    public mutating func repeated(_ question: String, isAsked: Bool = false, now: Date) -> Int? {
        let stems = Set(Stemmer.terms(question))
        if stems.isEmpty { return nil }
        asked = asked.filter { now.timeIntervalSince($0.at) <= Self.repeatSeconds && (isGood($0.id) || closed.contains($0.id)) }
        closed.formIntersection(asked.map(\.id))
        let wantsMore = Self.wantsMore(question)
        // "What else did you like?" is not "What did you like?".
        let same = asked.last { !(isAsked && closed.contains($0.id)) && $0.wantsMore == wantsMore && Double($0.stems.intersection(stems).count) >= Self.alike * Double($0.stems.union(stems).count) }
        guard let same else { return nil }
        if let at = index(same.id), Self.isFinished(cards[at].status) { startTimer(at, now: now) }
        return same.id
    }

    private static func wantsMore(_ question: String) -> Bool {
        question.lowercased().split { !$0.isLetter }.contains { ["ещё", "еще", "кроме", "else", "more", "besides"].contains($0) }
    }

    /// When the next card of the meeting may come up: one after the other, so that each of them is seen to come, and never
    /// later than one and a half seconds from now. The place is taken by asking.
    public mutating func turn(now: Date) -> Date {
        let turn = min(max(now, lastTurn.addingTimeInterval(Self.pause)), now.addingTimeInterval(Self.pause))
        lastTurn = turn
        return turn
    }

    /// The number of a card that will be shown later.
    public mutating func expect(_ question: String, now: Date) -> Int {
        count += 1
        asked.append((count, Set(Stemmer.terms(question)), Self.wantsMore(question), now))
        expected.insert(count)
        return count
    }

    public mutating func forget(_ id: Int) { expected.remove(id) }

    @discardableResult
    public mutating func add(_ question: String, isOwn: Bool, status: CardStatus = .waiting(.thinking), now: Date) -> Int {
        let id = expect(question, now: now)
        show(id, question, isOwn: isOwn, status: status)
        return id
    }

    public mutating func show(_ id: Int, _ question: String, isOwn: Bool, status: CardStatus = .waiting(.thinking)) {
        guard expected.remove(id) != nil else { return }
        cards.append(HintCard(id: id, question: question, isOwn: isOwn, status: status))
        // What its owner has pinned stays, however many there are.
        func isFree(_ card: HintCard) -> Bool { !card.isPinned && !card.isHovered }
        if cards.count > Self.most, let old = cards.dropLast().firstIndex(where: { $0.isTopic && isFree($0) }) ?? cards.dropLast().firstIndex(where: isFree) { cards.remove(at: old) }
    }

    /// A hint nobody has asked for, whole from the beginning. It takes the place of the one before and never that of an answer.
    /// It is not remembered as a question, so it keeps none from being answered. Nil when there is no room.
    public mutating func showTopic(_ subject: String, _ body: CardBody, now: Date) -> Int? {
        cards.removeAll { $0.isTopic && !$0.isPinned && !$0.isHovered }
        if cards.count >= Self.most { return nil }
        count += 1
        cards.append(HintCard(id: count, question: subject, isTopic: true, body: body, status: .done))
        startTimer(cards.count - 1, now: now)
        return count
    }

    /// The same may be asked again, also when its owner has closed the card.
    public mutating func forgetQuestion(_ id: Int) {
        asked.removeAll { $0.id == id }
        closed.remove(id)
    }

    /// Whether its answer is good for the same question.
    private func isGood(_ id: Int) -> Bool {
        if expected.contains(id) { return true }
        return switch self[id]?.status {
        case .waiting, .writing, .done: true
        case .none?, .limit, .trouble, nil: false
        }
    }

    // MARK: - Their way

    /// Its question is known better now. It is remembered by both.
    public mutating func change(_ id: Int, to question: String, now: Date) {
        asked.append((id, Set(Stemmer.terms(question)), Self.wantsMore(question), now))
        if let at = index(id) { cards[at].question = question }
    }

    /// Another whole answer in the place of the old one. Its time begins anew.
    public mutating func replace(_ id: Int, _ question: String, _ body: CardBody, now: Date) {
        change(id, to: question, now: now)
        guard let at = index(id) else { return }
        (cards[at].body, cards[at].status) = (body, .done)
        startTimer(at, now: now)
    }

    public mutating func update(_ id: Int, body: CardBody? = nil, status: CardStatus, now: Date) {
        guard let at = index(id) else { return }
        if let body { cards[at].body = body }
        let wasFinished = Self.isFinished(cards[at].status)
        cards[at].status = status
        if !Self.isFinished(status) { cards[at].timer = .idle } else if !wasFinished { startTimer(at, now: now) }
    }

    /// By its owner.
    public mutating func close(_ id: Int, now: Date) {
        remove(id)
        closed.insert(id)
        if let at = asked.lastIndex(where: { $0.id == id }) { asked[at].at = now }
    }

    public mutating func remove(_ id: Int) { cards.removeAll { $0.id == id } }

    /// The time stands while the card is pinned or the pointer is over it, and goes on from there.
    public mutating func pin(_ id: Int, _ isPinned: Bool, now: Date) { hold(id, now: now) { $0.isPinned = isPinned } }
    public mutating func hover(_ id: Int, _ isOver: Bool, now: Date) { hold(id, now: now) { $0.isHovered = isOver } }

    private mutating func hold(_ id: Int, now: Date, _ change: (inout HintCard) -> Void) {
        guard let at = index(id) else { return }
        change(&cards[at])
        let isHeld = cards[at].isPinned || cards[at].isHovered
        switch cards[at].timer {
        case .running(let end) where isHeld: cards[at].timer = .paused(left: max(end.timeIntervalSince(now), 0))
        case .paused(let left) where !isHeld: cards[at].timer = .running(endsAt: now.addingTimeInterval(left))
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
        if life <= 0 {
            cards[at].timer = .never
        } else if cards[at].isPinned || cards[at].isHovered {
            cards[at].timer = .paused(left: Double(life))
        } else {
            cards[at].timer = .running(endsAt: now.addingTimeInterval(Double(life)))
        }
    }

    public static func isFinished(_ status: CardStatus) -> Bool {
        switch status {
        case .waiting, .writing: false
        case .done, .none, .limit, .trouble: true
        }
    }
}
