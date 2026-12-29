/// One question to the model that tells questions from the rest.
public struct GateRequest: Equatable, Sendable {
    public var id: Int
    public var utterance: String
    /// What was said before it, the oldest first.
    public var context: [Utterance]
    /// The last question the owner has got a card for.
    public var previous: String
    /// When its last word was said.
    public var end: Double
}

/// Remembers what is said and hands over what may be a question, one at a time. Times as in `UtteranceJoiner`.
public struct GateQueue: Sendable {
    public enum Skip: String, Sendable { case filler, context, overload }

    private struct Line { var number: Int, said: Utterance }
    private struct Waiting {
        /// The numbers of the lines it is made of.
        var lines: [Int]
        var said: Utterance
    }

    static let mostWaiting = 2, mostContext = 8, contextSeconds = 90.0, contextLength = 1200, mostWords = 40
    static let replySeconds = 3.0, unfinishedSeconds = 6.0, previousSeconds = 180.0, echoSeconds = 3.0

    private var lines: [Line] = []
    private var waiting: [Waiting] = []
    private var asked: (id: Int, what: Waiting)?
    /// The beginning of a question whose end has not been heard yet.
    private var unfinished: (what: Waiting, until: Double)?
    private var previous: (text: String, at: Double)?
    private var count = 0

    public init() {}

    public var isAsking: Bool { asked != nil }

    /// Nil: it will be asked about, unless something better pushes it out.
    @discardableResult
    public mutating func add(_ said: Utterance) -> Skip? {
        let isReply = said.voice == .them && lines.contains { line in
            line.said.voice == .me && !isEcho(line.said) && (0...Self.replySeconds).contains(said.start - line.said.end)
        }
        let verdict = QuestionCue.verdict(said.text, isReply: isReply)
        if let unfinished, said.start > unfinished.until { self.unfinished = nil }
        let goesOn = said.voice == .them && unfinished != nil
        if verdict == .filler && !goesOn { return .filler }
        count += 1
        lines.append(Line(number: count, said: said))
        lines.removeAll { $0.said.end < said.end - Self.contextSeconds * 2 }
        if said.voice == .me { return .context }
        if goesOn, let begun = unfinished?.what {
            unfinished = nil
            return wait(Self.join(begun, Waiting(lines: [count], said: said)))
        }
        return verdict == .candidate ? wait(Waiting(lines: [count], said: said)) : .context
    }

    /// What to ask now. Nil while an answer is on its way.
    public mutating func next(now: Double) -> GateRequest? {
        if asked != nil || waiting.isEmpty { return nil }
        let next = waiting.removeFirst()
        count += 1
        asked = (count, next)
        let words = next.said.text.split(separator: " ")
        let before = previous.flatMap { now - $0.at <= Self.previousSeconds ? $0.text : nil } ?? ""
        return GateRequest(id: count, utterance: words.suffix(Self.mostWords).joined(separator: " "), context: context(of: next, words), previous: before, end: next.said.end)
    }

    /// The question for a card, if it was one. `verdict` is nil when the model has not answered: then an obvious question
    /// goes on by itself.
    public mutating func answered(_ id: Int, _ verdict: GateVerdict?, mode: HintMode, now: Double) -> GateQuestion? {
        guard let asked, asked.id == id else { return nil }
        self.asked = nil
        switch verdict {
        case .nothing: return nil
        case .unfinished:
            hold(asked.what, now: now)
            return nil
        case .question(let question):
            remember(question.text, now: now)
            return question
        case nil:
            guard QuestionCue.isObvious(asked.what.said.text) else { return nil }
            let words = asked.what.said.text.split(separator: " ").suffix(Self.mostWords).joined(separator: " ")
            let question = GateQuestion(asked: words, mode: mode)
            remember(question.text, now: now)
            return question
        }
    }

    /// The owner has asked something himself.
    public mutating func remember(_ question: String, now: Double) { previous = (question, now) }

    // MARK: -

    /// What came next may be here already.
    private mutating func hold(_ what: Waiting, now: Double) {
        let last = what.lines.last ?? 0
        guard let next = lines.first(where: { $0.number > last && $0.said.voice == .them }) else {
            unfinished = (what, now + Self.unfinishedSeconds)
            return
        }
        guard next.said.start <= what.said.end + Self.unfinishedSeconds else { return }
        waiting.removeAll { $0.lines.contains(next.number) }
        waiting.insert(Self.join(what, Waiting(lines: [next.number], said: next.said)), at: 0)
        _ = trim()
    }

    private static func join(_ first: Waiting, _ second: Waiting) -> Waiting {
        var both = first
        both.lines += second.lines
        both.said.text += " " + second.said.text
        both.said.end = second.said.end
        return both
    }

    private mutating func wait(_ what: Waiting) -> Skip? {
        waiting.append(what)
        return trim() == what.lines ? .overload : nil
    }

    /// The one that had to go: first those that do not even sound like a question, then the oldest.
    private mutating func trim() -> [Int]? {
        if waiting.count <= Self.mostWaiting { return nil }
        return waiting.remove(at: waiting.firstIndex { !QuestionCue.asks($0.said.text) } ?? 0).lines
    }

    private func context(of what: Waiting, _ words: [Substring]) -> [Utterance] {
        var context: [Utterance] = [], length = 0
        func add(_ said: Utterance) -> Bool {
            let room = Self.contextLength - length
            if context.count >= Self.mostContext || room < 40 { return false }
            var said = said
            // The end of a long one is what the question goes on from.
            if said.text.count > room { said.text = "…" + said.text.suffix(room - 1) }
            context.append(said)
            length += said.text.count
            return true
        }
        // The beginning of a long one is too much for the question itself.
        if words.count > Self.mostWords {
            let rest = words.dropLast(Self.mostWords).suffix(100).joined(separator: " ")
            _ = add(Utterance(voice: what.said.voice, start: what.said.start, end: what.said.end, text: rest))
        }
        let earlier = lines.filter { $0.said.start < what.said.start && !what.lines.contains($0.number) && what.said.start - $0.said.end <= Self.contextSeconds }
        for line in earlier.sorted(by: { $0.said.start > $1.said.start }) where !(line.said.voice == .me && isEcho(line.said)) {
            if !add(line.said) { break }
        }
        return context.reversed()
    }

    /// Without headphones the microphone hears the others too.
    private func isEcho(_ mine: Utterance) -> Bool {
        func words(_ text: String) -> Set<String> { Set(QuestionCue.words(text).filter { $0.count >= 3 }) }
        let own = words(mine.text)
        if own.isEmpty { return false }
        let theirs = lines.filter {
            $0.said.voice == .them && $0.said.start < mine.end + Self.echoSeconds && $0.said.end > mine.start - Self.echoSeconds
        }.reduce(into: Set<String>()) { $0.formUnion(words($1.said.text)) }
        return own.intersection(theirs).count * 2 > own.count
    }
}

extension GateQuestion {
    /// Straight from what was asked, without a model: the owner's own question, or one the model was too late for.
    /// `previous` helps a short one that goes on from the last.
    public init(asked text: String, mode: HintMode, previous: String = "") {
        func terms(_ text: String) -> [String] {
            QuestionCue.words(text).filter { Stemmer.term($0) != nil && $0.count > 1 }
        }
        let own = terms(text), first = QuestionCue.words(text).prefix(2)
        let goesOn = own.count < 5 || ["а", "и", "and"].contains(first.first) || first.elementsEqual(["what", "about"])
        self.init(text: text, terms: Array(own.prefix(12)), kind: mode == .work ? .notes : .general, earlierTerms: goesOn ? Array(terms(previous).prefix(6)) : [])
    }
}
