import Foundation

/// Without headphones the microphone of the owner hears the others too, often in slightly other words.
enum Echo {
    enum Verdict: Equatable, Sendable {
        case echo, own
        /// It sounds while they speak, and its words tell too little.
        case unclear
    }

    static let seconds = 3.0
    /// How long the words of the others are waited for, and how long when they were speaking at the same time.
    static let wait = 1.5, longestWait = 10.0

    /// When it can be told. `since`: when the owner's words came, `othersSince`: when the others began to say what has no
    /// words yet.
    static func isKnown(_ mine: Utterance, since: Double, othersSince: Double?) -> Double {
        since + (othersSince.map { $0 < mine.end } == true ? longestWait : wait)
    }

    /// `others`: what they have said, in phrases or in utterances.
    static func verdict(_ mine: Utterance, others: [Utterance]) -> Verdict {
        func words(_ text: String) -> Set<String> { Set(QuestionCue.words(text).filter { $0.count >= 3 }) }
        let near = others.filter { $0.start < mine.end + seconds && $0.end > mine.start - seconds }
        // An echo sounds while they speak. What he says after them is his own, also in their words.
        var together = 0.0, end = mine.start
        for said in near.sorted(by: { $0.start < $1.start }) {
            together += max(min(said.end, mine.end) - max(said.start, end), 0)
            end = max(end, said.end)
        }
        let part = together / max(mine.end - mine.start, 0.1)
        if part < 0.5 { return .own }
        let own = words(mine.text)
        if own.isEmpty { return .unclear }
        let shared = own.intersection(near.reduce(into: Set<String>()) { $0.formUnion(words($1.text)) }).count
        if shared * 2 > own.count || (part >= 0.7 && shared * 3 >= own.count) { return .echo }
        return shared * 3 >= own.count ? .unclear : .own
    }
}
