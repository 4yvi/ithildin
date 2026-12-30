/// One question to the model that tells questions from the rest.
public struct GateRequest: Equatable, Sendable {
    public var id: Int
    /// Who has said it.
    public var voice: Voice
    public var utterance: String
    /// What was said before it, the oldest first.
    public var context: [Utterance]
    /// The last question the owner has got a card for.
    public var previous: String
    /// When its last word was said.
    public var end: Double
    /// Its end is a question by its mark or its sound.
    public var isAsked = false
    /// The question of the same person it follows and may only explain.
    public var explains: Clarity.Asked?

    /// Whether an answer to `draft`, asked before the question was over, answers this one too. One word more or less may turn
    /// a question round, another ending of a word does not.
    public func isAnswered(by draft: GateRequest) -> Bool {
        let own = QuestionCue.words(utterance), other = QuestionCue.words(draft.utterance)
        return voice == draft.voice && isAsked && previous == draft.previous && abs(end - draft.end) <= 1 && own.count == other.count
            && zip(own, other).allSatisfy { one, two in one == two || Stemmer.term(one).map { $0 == Stemmer.term(two) } == true }
    }
}

/// Remembers what is said and hands over what may be a question, one at a time. Times as in `UtteranceJoiner`.
public struct GateQueue: Sendable {
    public enum Skip: String, Sendable { case filler, context, overload, echo }

    private struct Line {
        var number: Int, said: Utterance
        /// Somebody has been asked about it.
        var isJudged = false
    }
    private struct Waiting {
        /// The numbers of the lines it is made of.
        var lines: [Int]
        var said: Utterance
    }
    /// Something the owner has said. Without headphones it may be the others, heard by the microphone, and their words often
    /// come later than this copy.
    private struct Held { var what: Waiting, since: Double }

    static let mostWaiting = 4, mostContext = 8, contextSeconds = 90.0, contextLength = 1200, mostWords = 40
    static let replySeconds = 3.0, unfinishedSeconds = 6.0, goesOnSeconds = 1.5, previousSeconds = 180.0

    private var lines: [Line] = []
    private var waiting: [Waiting] = []
    private var held: [Held] = []
    /// What the others have said, also what is no whole utterance yet.
    private var heard: [HeardPhrase] = []
    private var asked: (id: Int, what: Waiting)?
    /// The beginning of a question whose end has not been heard yet.
    private var unfinished: (what: Waiting, until: Double)?
    private var previous: (text: String, at: Double)?
    private var count = 0

    public init() {}

    public var isAsking: Bool { asked != nil }

    /// The words of the others as they come. An echo is known by them.
    public mutating func hear(_ phrase: HeardPhrase) {
        if phrase.voice == .me { return }
        heard.append(phrase)
        heard.removeAll { $0.end < phrase.end - Self.contextSeconds }
    }

    /// Nil: it will be asked about, unless something better pushes it out or it turns out to be an echo. `now`: right after its
    /// last word when nothing is said. `isContext`: it only helps to understand what comes after it, whatever it says.
    @discardableResult
    public mutating func add(_ said: Utterance, now: Double? = nil, isContext: Bool = false) -> Skip? {
        let now = now ?? said.end
        let isReply = said.voice == .them && lines.contains { line in
            line.said.voice == .me && !isEcho(line.said) && (0...Self.replySeconds).contains(said.start - line.said.end)
        }
        let cue = QuestionCue.verdict(said.text, isReply: isReply), verdict = said.isAsked && cue != .filler ? .candidate : cue
        if let unfinished, said.start > unfinished.until { self.unfinished = nil }
        let goesOn = unfinished?.what.said.voice == said.voice
        if verdict == .filler && !goesOn { return .filler }
        count += 1
        lines.append(Line(number: count, said: said))
        lines.removeAll { $0.said.end < said.end - Self.contextSeconds * 2 }
        if isContext { return .context }
        if goesOn, let begun = unfinished?.what {
            unfinished = nil
            return wait(Self.join(begun, Waiting(lines: [count], said: said)), now: now)
        }
        return verdict == .candidate ? wait(Waiting(lines: [count], said: said), now: now) : .context
    }

    /// A question of the others ended there, and nobody knew when it was added. False when somebody has been asked about it
    /// already, or there is none.
    public mutating func asked(at: Double, now: Double) -> Bool {
        guard let index = lines.lastIndex(where: { $0.said.voice == .them && Utterance.isEnd($0.said.end, near: at) }), !lines[index].isJudged else { return false }
        let number = lines[index].number
        lines[index].said.isAsked = true
        if let place = waiting.firstIndex(where: { $0.lines.last == number }) {
            waiting[place].said.isAsked = true
        } else if !waiting.contains(where: { $0.lines.contains(number) }) {
            _ = wait(Waiting(lines: [number], said: lines[index].said), now: now)
        }
        return true
    }

    /// Lets those of the owner go on whose time has come, and names those that were an echo. `othersSince`: when the others
    /// began to say what has no words yet.
    public mutating func release(now: Double, othersSince: Double? = nil) -> [(said: Utterance, skip: Skip)] {
        var gone: [(Utterance, Skip)] = []
        let due = held.filter { Self.end(of: $0, othersSince) <= now }
        held.removeAll { Self.end(of: $0, othersSince) <= now }
        for what in due.map(\.what) {
            if isEcho(what.said) { gone.append((what.said, .echo)) } else if let skip = line(up: what) { gone.append((what.said, skip)) }
        }
        return gone
    }

    /// When to call `release` again.
    public func nextDeadline(othersSince: Double? = nil) -> Double? { held.map { Self.end(of: $0, othersSince) }.min() }

    private static func end(of held: Held, _ othersSince: Double?) -> Double {
        Echo.isKnown(held.what.said, since: held.since, othersSince: othersSince)
    }

    /// What to ask now. Nil while an answer is on its way. The others come first.
    public mutating func next(now: Double) -> GateRequest? {
        if asked != nil || waiting.isEmpty { return nil }
        let next = waiting.remove(at: waiting.firstIndex { $0.said.voice == .them } ?? 0)
        count += 1
        asked = (count, next)
        for index in lines.indices where next.lines.contains(lines[index].number) { lines[index].isJudged = true }
        let words = next.said.text.split(separator: " ")
        let before = previous.flatMap { now - $0.at <= Self.previousSeconds ? $0.text : nil } ?? ""
        return GateRequest(id: count, voice: next.said.voice, utterance: words.suffix(Self.mostWords).joined(separator: " "), context: context(of: next, words), previous: before, end: next.said.end, isAsked: next.said.endsAsQuestion)
    }

    /// What `next` will say if the last of these is the next question. Changes nothing.
    public func foresee(_ said: [Utterance], now: Double) -> GateRequest? {
        guard let last = said.last else { return nil }
        var then = self
        for before in said.dropLast() { then.add(before, now: now) }
        (then.asked, then.waiting) = (nil, [])
        then.add(last, now: now)
        return then.next(now: now)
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
            guard asked.what.said.isAsked || QuestionCue.isObvious(asked.what.said.text) else { return nil }
            return asItIs(asked.what, mode: mode, now: now)
        }
    }

    /// The model took a whole question for the beginning of one, and nothing has followed: it goes on as if the model had not
    /// answered, once. `isGoingOn`: this side is saying something that is not whole yet.
    public mutating func overdue(mode: HintMode, now: Double, isGoingOn: (Voice) -> Bool) -> (question: GateQuestion, said: Utterance)? {
        guard let what = unfinished?.what, let deadline = unfinishedDeadline(isGoingOn: isGoingOn), deadline <= now else { return nil }
        unfinished = nil
        return (asItIs(what, mode: mode, now: now), what.said)
    }

    /// When to call `overdue`. Nil when nothing waits that was over by its sound or its mark.
    public func unfinishedDeadline(isGoingOn: (Voice) -> Bool) -> Double? {
        guard let unfinished, unfinished.what.said.endsAsQuestion else { return nil }
        return isGoingOn(unfinished.what.said.voice) ? unfinished.until : unfinished.what.said.end + Self.goesOnSeconds
    }

    private mutating func asItIs(_ what: Waiting, mode: HintMode, now: Double) -> GateQuestion {
        let question = GateQuestion(asked: what.said.text.split(separator: " ").suffix(Self.mostWords).joined(separator: " "), mode: mode)
        remember(question.text, now: now)
        return question
    }

    /// The owner has asked something himself.
    public mutating func remember(_ question: String, now: Double) { previous = (question, now) }

    /// Something the others have said may be a question, and nobody has decided about it yet. `isSure`: it ended as one.
    public func hasQuestion(isSure: Bool = false) -> Bool {
        ([asked?.what, unfinished?.what].compactMap(\.self) + waiting).contains { $0.said.voice == .them && (!isSure || $0.said.endsAsQuestion) }
    }

    /// Whether the answer to this one is still waited for.
    public func isAsking(_ id: Int) -> Bool { asked?.id == id }

    /// Whether somebody is or will be asked about it, or its rest is waited for.
    public func hasOpen(_ said: Utterance) -> Bool {
        let open = ([asked?.what, unfinished?.what].compactMap(\.self) + waiting + held.map(\.what)).flatMap(\.lines)
        return lines.contains { $0.said.voice == said.voice && $0.said.end == said.end && open.contains($0.number) }
    }

    /// What the others have said since then was for somebody else. An answer that is on its way comes to nobody.
    public mutating func forget(since: Double) {
        func isGone(_ said: Utterance) -> Bool { said.voice == .them && said.end >= since }
        lines.removeAll { isGone($0.said) }
        waiting.removeAll { isGone($0.said) }
        heard.removeAll { $0.end >= since }
        if let asked, isGone(asked.what.said) { self.asked = nil }
        if let unfinished, isGone(unfinished.what.said) { self.unfinished = nil }
        if let previous, previous.at >= since { self.previous = nil }
    }

    // MARK: -

    /// What came next may be here already.
    private mutating func hold(_ what: Waiting, now: Double) {
        let last = what.lines.last ?? 0
        guard let next = lines.first(where: { $0.number > last && $0.said.voice == what.said.voice }) else {
            unfinished = (what, now + Self.unfinishedSeconds)
            return
        }
        guard next.said.start <= what.said.end + Self.unfinishedSeconds else {
            // Too late to be the rest of it.
            unfinished = (what, now)
            return
        }
        waiting.removeAll { $0.lines.contains(next.number) }
        held.removeAll { $0.what.lines.contains(next.number) }
        let both = Self.join(what, Waiting(lines: [next.number], said: next.said))
        if both.said.voice == .me { return held.append(Held(what: both, since: now)) }
        waiting.insert(both, at: 0)
        _ = trim()
    }

    private static func join(_ first: Waiting, _ second: Waiting) -> Waiting {
        var both = first
        both.lines += second.lines
        both.said.text += " " + second.said.text
        both.said.end = second.said.end
        both.said.isAsked = second.said.isAsked
        return both
    }

    private mutating func wait(_ what: Waiting, now: Double) -> Skip? {
        if what.said.voice == .them { return line(up: what) }
        held.append(Held(what: what, since: now))
        return nil
    }

    private mutating func line(up what: Waiting) -> Skip? {
        waiting.append(what)
        return trim() == what.lines ? .overload : nil
    }

    /// The one that had to go: first those that do not even sound like a question, then the owner's, then the oldest.
    private mutating func trim() -> [Int]? {
        if waiting.count <= Self.mostWaiting { return nil }
        return waiting.remove(at: waiting.firstIndex { !QuestionCue.asks($0.said.text) } ?? waiting.firstIndex { $0.said.voice == .me } ?? 0).lines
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

    private func isEcho(_ mine: Utterance) -> Bool {
        let others = heard.map { Utterance(voice: .them, start: $0.start, end: $0.end, text: $0.text) } + lines.map(\.said).filter { $0.voice == .them }
        return Echo.verdict(mine, others: others) == .echo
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
