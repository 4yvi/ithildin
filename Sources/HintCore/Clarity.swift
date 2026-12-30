import Foundation

/// A question and what the same person goes on to say about it: "What have we done? We wanted to ship the dome." Tells which
/// question something may belong to, and collects what is no question itself. Whatever may be one goes its usual way at once.
/// Whether it changes anything is for the model to say. Pure. Times as in `UtteranceJoiner`.
public struct Clarity: Sendable {
    /// The question that may be explained, with what has been said about it so far.
    public struct Asked: Equatable, Sendable {
        public var id: Int
        public var question: String
    }

    /// Something was said about a question, and it is to be asked about now.
    public struct Due: Sendable {
        public var id: Int, card: Int
        public var request: GateRequest
        /// When its parts ended.
        public var ends: [Double]
    }

    /// What a side is doing now: the words that are not whole yet, and whether it goes on.
    public typealias Side = (open: Utterance?, isGoingOn: Bool)

    private enum Fate {
        case talk
        /// It may be a question, and the queue has it.
        case pending
        /// It was one.
        case question
        /// Nobody needs to be asked about it again.
        case spent
    }
    private struct Line { var said: Utterance, since: Double, fate: Fate }

    private enum Stage: Equatable {
        case open
        /// Somebody is reading what was said until then.
        case reading(until: Double)
        case updated
    }
    private struct Open {
        var id: Int, question: String, voice: Voice, end: Double
        /// Nil until it is known whether it is a question.
        var card: Int?
        var stage = Stage.open
    }

    static let follows = 4.0, longest = 6.0, quiet = 1.2, keeps = 90.0, mostContext = 6

    private var opens: [Open] = [], count = 0
    private var lines: [Line] = []
    /// The others, also what is no whole utterance yet. An echo is known by them.
    private var heard: [Utterance] = []

    public init() {}

    // MARK: - What is said

    public mutating func hear(_ phrase: HeardPhrase) {
        if phrase.voice == .me { return }
        heard.append(Utterance(voice: .them, start: phrase.start, end: phrase.end, text: phrase.text))
        heard.removeAll { $0.end < phrase.end - Self.keeps }
    }

    /// Everything, also what means nothing: it may stand between a question and its explanation. `isPending`: the queue takes it
    /// for what may be a question.
    public mutating func add(_ said: Utterance, now: Double, isPending: Bool) {
        lines.append(Line(said: said, since: now, fate: isPending ? .pending : .talk))
        lines.removeAll { $0.said.end < now - Self.keeps }
        lines.sort { $0.said.start < $1.said.start }
        opens.removeAll { $0.end < now - Self.keeps }
    }

    /// The queue has learned that what the others have said there was a question.
    public mutating func asked(at: Double) {
        if let index = lines.lastIndex(where: { $0.said.voice == .them && Utterance.isEnd($0.said.end, near: at) }) { lines[index].fate = .pending }
    }

    /// What the queue has given up without a word to anybody is talk like the rest, and nothing waits for it. `isOpen`: whether
    /// the queue still has it.
    public mutating func settle(isOpen: (Utterance) -> Bool) {
        for index in lines.indices where lines[index].fate == .pending && !isOpen(lines[index].said) { lines[index].fate = .talk }
    }

    public mutating func forgetEcho(_ said: Utterance) { lines.removeAll { $0.said == said } }

    // MARK: - Questions

    /// Somebody is asked whether this is a question. What comes next may explain it already.
    public mutating func begin(_ request: GateRequest) {
        count += 1
        opens.append(Open(id: count, question: request.utterance, voice: request.voice, end: request.end))
    }

    public mutating func decided(_ request: GateRequest, isQuestion: Bool) {
        if let index = index(of: request) { lines[index].fate = isQuestion ? .question : .talk }
        opens.removeAll { $0.card == nil && $0.voice == request.voice && $0.end == request.end && !isQuestion }
    }

    /// It has a card of its own.
    public mutating func opened(_ card: Int, _ question: String, voice: Voice, end: Double) {
        for index in lines.indices where lines[index].said.voice == voice && lines[index].said.end == end { lines[index].fate = .question }
        if let index = opens.lastIndex(where: { $0.voice == voice && $0.end == end && $0.card == nil }) {
            (opens[index].card, opens[index].question) = (card, question)
            return
        }
        count += 1
        opens.append(Open(id: count, question: question, voice: voice, end: end, card: card))
        opens.sort { $0.end < $1.end }
    }

    public func knows(card: Int) -> Bool { opens.contains { $0.card == card } }
    /// Of a question that can still be updated.
    public func card(of id: Int) -> Int? { opens.first { $0.id == id && $0.stage != .updated }?.card }
    /// Whether it is still wanted to know what was said about it.
    public func isReading(_ id: Int) -> Bool { opens.contains { if case .reading = $0.stage { $0.id == id } else { false } } }

    /// There is one for a question.
    public mutating func update(_ id: Int) { if let index = opens.firstIndex(where: { $0.id == id }) { opens[index].stage = .updated } }

    /// What was read changes nothing. More may come.
    public mutating func nothingNew(_ id: Int) {
        guard let index = opens.firstIndex(where: { $0.id == id }), case .reading(let end) = opens[index].stage else { return }
        for line in lines.indices where lines[line].said.voice == opens[index].voice && lines[line].fate == .talk && lines[line].said.end > opens[index].end && lines[line].said.end <= end {
            lines[line].fate = .spent
        }
        opens[index].stage = .open
    }

    public mutating func forget(card: Int) { opens.removeAll { $0.card == card } }

    /// What the others have said since then was for somebody else.
    public mutating func forgetOthers(since: Double) {
        opens.removeAll { open in
            if open.voice == .me { return false }
            if case .reading(let end) = open.stage, end >= since { return true }
            return open.end >= since
        }
        lines.removeAll { $0.said.voice == .them && $0.said.end >= since }
        heard.removeAll { $0.end >= since }
    }

    // MARK: - What belongs together

    /// The question this one may go on from.
    public func explained(by next: Utterance) -> Asked? {
        for open in opens.reversed() where open.stage != .updated && open.end < next.end {
            let chain = chain(open, with: next)
            guard chain.contains(where: { $0.said == next }) else { continue }
            let between = chain.filter { $0.fate == .talk && $0.said != next && $0.said.start < next.start }.map(\.said.text)
            return Asked(id: open.id, question: ([open.question] + between).joined(separator: " "))
        }
        return nil
    }

    public func explained(by request: GateRequest) -> Asked? { index(of: request).flatMap { explained(by: lines[$0].said) } }

    private func index(of request: GateRequest) -> Int? { lines.lastIndex { $0.said.voice == request.voice && $0.said.end == request.end } }

    /// What the same voice has said right after it, up to its next question.
    private func chain(_ open: Open, with next: Utterance? = nil) -> [Line] {
        var all = lines
        if let next, !all.contains(where: { $0.said == next }) { all.append(Line(said: next, since: next.end, fate: .talk)) }
        let others = heard + all.map(\.said).filter { $0.voice == .them }
        var chain: [Line] = []
        for line in all where line.said.voice == open.voice && line.said.start >= open.end - 0.3 && line.said.end > open.end {
            let part = line.said
            guard line.fate != .question, part.start <= (chain.first.map { $0.said.start + Self.longest } ?? open.end + Self.follows) else { break }
            let isBetween = all.contains { line in
                let other = line.said
                return other.voice != part.voice && other.end > open.end && other.start < part.start && (other.voice == .them || Echo.verdict(other, others: others) == .own)
            }
            if isBetween { break }
            if part.voice == .me && Echo.verdict(part, others: others) != .own { continue }
            if QuestionCue.verdict(part.text) == .filler { continue }
            chain.append(line)
        }
        return chain
    }

    // MARK: - When it is whole

    /// What to ask about now.
    public mutating func due(now: Double, side: (Voice) -> Side) -> Due? {
        for index in opens.indices {
            let open = opens[index]
            guard let card = open.card, let (parts, deadline) = whole(open, side(open.voice)), deadline <= now else { continue }
            let end = parts.last?.end ?? open.end
            opens[index].stage = .reading(until: end)
            let text = parts.map(\.text).joined(separator: " ").split(separator: " ").prefix(UtteranceJoiner.mostWords).joined(separator: " ")
            let request = GateRequest(
                id: 0, voice: open.voice, utterance: text, context: context(of: open), previous: "", end: end, explains: Asked(id: open.id, question: open.question)
            )
            return Due(id: open.id, card: card, request: request, ends: parts.map(\.end))
        }
        return nil
    }

    /// When to call `due`.
    public func nextDeadline(side: (Voice) -> Side) -> Double? { opens.compactMap { whole($0, side($0.voice))?.deadline }.min() }

    /// Something has been said about a question that nobody has been asked about yet.
    public func isCollecting(side: (Voice) -> Side) -> Bool { opens.contains { whole($0, side($0.voice)) != nil } }

    /// Its parts so far and when they are enough. Nil as long as one of them may be a question.
    private func whole(_ open: Open, _ side: Side) -> (parts: [Utterance], deadline: Double)? {
        if open.card == nil || open.stage != .open { return nil }
        let chain = chain(open, with: side.open), parts = chain.filter { $0.fate == .talk }
        guard let first = parts.first, let last = parts.last, !chain.contains(where: { $0.fate == .pending }) else { return nil }
        let latest = first.said.start + Self.longest
        var deadline = side.isGoingOn ? latest : min(last.said.end + Self.quiet, latest)
        // The words of the others, if it is only an echo of them, come later.
        if open.voice == .me { deadline = max(deadline, Echo.isKnown(last.said, since: last.since, othersSince: nil)) }
        return (parts.map(\.said), deadline)
    }

    private func context(of open: Open) -> [Utterance] {
        let all = lines.map(\.said), others = heard + all.filter { $0.voice == .them }
        let before = all.filter { $0.end < open.end - 0.7 && ($0.voice == .them || Echo.verdict($0, others: others) == .own) }
        return before.suffix(Self.mostContext).map { said in
            var said = said
            if said.text.count > 300 { said.text = "…" + said.text.suffix(299) }
            return said
        }
    }
}
