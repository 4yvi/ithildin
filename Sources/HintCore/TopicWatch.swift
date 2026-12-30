import Foundation

/// Follows a work meeting and tells when its subject may be worth a card although nobody has asked anything. Pure. Times are
/// seconds of the clock of the sound.
public struct TopicWatch: Sendable {
    public enum Reason: String, Sendable {
        /// The notes know something about what is being said.
        case notes
        /// Something is being chosen or weighed.
        case choice
    }

    /// What to look up before anybody is asked.
    public struct Look: Equatable, Sendable {
        public var words: [String]
        public var isChoice: Bool
    }

    static let keeps = 180.0, said = 120.0, recent = 40.0, choice = 15.0
    static let pause = 15.0, afterCard = 40.0, afterAnswer = 10.0, mostInHour = 150, leastScore = 22.0, mostShown = 20

    private var lines: [Utterance] = []
    /// Of the owner, until it is known whether they are his own.
    private var held: [(said: Utterance, since: Double)] = []
    /// What the others have said, also what is no whole utterance yet.
    private var heard: [Utterance] = []
    /// The others have said something since the last look.
    private var isNew = false
    private var asked: [Double] = [], lastCard = -Double.infinity, lastAnswer = -Double.infinity
    /// Where the questions ended that go to a card of their own.
    private var questions: [Double] = []
    /// What the cards of this meeting have said.
    private var shown: [String] = []

    public init() {}

    /// The words of the others as they come. An echo is known by them.
    public mutating func hear(_ phrase: HeardPhrase) {
        if phrase.voice == .me { return }
        heard.append(Utterance(voice: .them, start: phrase.start, end: phrase.end, text: phrase.text))
        heard.removeAll { $0.end < phrase.end - Self.keeps }
    }

    public mutating func add(_ said: Utterance, now: Double) {
        if said.voice == .me { return held.append((said, now)) }
        keep(said)
        if QuestionCue.verdict(said.text) != .filler { isNew = true }
    }

    /// What ended there is a question and gets its own answer, so it is no reason for a topic too.
    public mutating func opened(questionAt end: Double) {
        questions = questions.filter { $0 > end - Self.keeps } + [end]
        if !lines.contains(where: { $0.voice == .them && $0.end > end && !isQuestion($0) }) { isNew = false }
    }

    private func isQuestion(_ said: Utterance) -> Bool { questions.contains { Utterance.isEnd(said.end, near: $0) } }

    /// Lets those of the owner in that are surely his.
    public mutating func release(now: Double, othersSince: Double? = nil) {
        func isDue(_ one: (said: Utterance, since: Double)) -> Bool { Echo.isKnown(one.said, since: one.since, othersSince: othersSince) <= now }
        let due = held.filter(isDue).map(\.said), others = heard + lines.filter { $0.voice == .them }
        held.removeAll(where: isDue)
        for said in due where Echo.verdict(said, others: others) == .own && othersSince.map({ $0 < said.end }) != true { keep(said) }
    }

    private mutating func keep(_ said: Utterance) {
        lines.insert(said, at: lines.lastIndex { $0.start <= said.start }.map { $0 + 1 } ?? 0)
        let latest = lines.map(\.end).max() ?? said.end
        lines.removeAll { $0.end < latest - Self.keeps }
    }

    /// Nil when there is nothing new or it is too soon. `isBusy`: a question comes first, and this can wait for a moment.
    public mutating func look(now: Double, isBusy: Bool) -> Look? {
        guard isNew else { return nil }
        // What is past needs no hint.
        guard let last = lines.last(where: { $0.voice == .them }), last.end > now - Self.choice else {
            isNew = false
            return nil
        }
        if isBusy || !mayAsk(now: now) { return nil }
        isNew = false
        var words: [String] = []
        for word in lines.filter({ $0.end > now - Self.recent && !isQuestion($0) }).flatMap({ Stemmer.words($0.text) }) where word.count > 2 || word.first?.isNumber == true {
            if !words.contains(word) { words.append(word) }
        }
        // The owner's own words only help to find something.
        return Look(words: words, isChoice: lines.contains { $0.voice == .them && $0.end > now - Self.choice && !isQuestion($0) && Self.weighs($0.text) })
    }

    /// What to ask, if there is a reason. Counts as asked. `found`: by the rare ones of the words.
    public mutating func request(_ look: Look, _ found: NoteSearch, now: Double) -> TopicRequest? {
        let notes = found.hits.filter { $0.found >= 2 }
        guard let reason: Reason = notes.contains(where: { $0.score > Self.leastScore }) ? .notes : look.isChoice ? .choice : nil else { return nil }
        guard mayAsk(now: now) else { return nil }
        asked.append(now)
        return TopicRequest(reason: reason, said: lines.filter { $0.end > now - Self.said }, notes: notes, shown: shown)
    }

    private mutating func mayAsk(now: Double) -> Bool {
        asked.removeAll { $0 <= now - 3600 }
        return asked.last.map { now - $0 >= Self.pause } != false && now - lastCard >= Self.afterCard && now - lastAnswer >= Self.afterAnswer && asked.count < Self.mostInHour
    }

    /// A card with a topic has come up.
    public mutating func showed(_ subject: String, _ lead: String, now: Double) {
        lastCard = now
        remember(subject, lead)
    }

    /// A question has got its card. `lead` is empty when nothing was found.
    /// `old`: the question this one has taken the place of.
    public mutating func answered(_ question: String, _ lead: String, insteadOf old: String? = nil, now: Double) {
        lastAnswer = now
        if let old { shown.removeAll { $0.hasPrefix(old + ": ") } }
        remember(question, lead.isEmpty ? "asked, and there is nothing about it in the notes" : lead)
    }

    /// Said by a card of any kind: nobody needs to hear it twice.
    private mutating func remember(_ subject: String, _ lead: String) {
        shown = (shown + ["\(subject): \(lead)"]).suffix(Self.mostShown)
    }

    static func weighs(_ text: String) -> Bool {
        let words = QuestionCue.words(text)
        return words.contains { word in choosing.contains(word) || beginnings.contains { word.hasPrefix($0) } }
            || zip(words, words.dropFirst()).contains { $0 == "как" && ["сделать", "делать"].contains($1) || $0.hasPrefix("давай") && $1.hasPrefix("возьм") }
    }

    private static let choosing: Set<String> = ["или", "лучше", "выбрать", "против", "or", "better", "option", "options", "choose", "versus", "vs"]
    private static let beginnings = ["вариант", "выбор", "подход"]
}
