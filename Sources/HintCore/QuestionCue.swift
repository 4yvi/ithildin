/// A first look at an utterance without any model: most of what is said needs none.
public enum QuestionCue {
    public enum Verdict: Equatable, Sendable {
        /// "Yes", "right?": not even worth remembering.
        case filler
        /// Helps to understand what comes after it.
        case context
        /// May be a question.
        case candidate
    }

    /// `isReply`: said right after the owner has spoken, where "And the second one" may well be a question.
    public static func verdict(_ text: String, isReply: Bool = false) -> Verdict {
        let words = Self.words(text)
        if words.reduce(0, { $0 + $1.count }) < 3 || words.allSatisfy(fillers.contains) { return .filler }
        if asks(text) || (isReply && words.count <= 4) { return .candidate }
        return .context
    }

    /// Has a question mark or a word that asks.
    public static func asks(_ text: String) -> Bool {
        if text.contains("?") { return true }
        let words = Self.words(text)
        return words.contains { word in asking.contains(word) || beginnings.contains { word.hasPrefix($0) } }
            || zip(words, words.dropFirst()).contains { pairs.contains($0 + " " + $1) }
    }

    /// Surely one, also without a model: it ends as a question, or a short one begins like a question or a request.
    static func isObvious(_ text: String) -> Bool {
        if Utterance.endsAsQuestion(text) { return true }
        let words = words(text).drop { leads.contains($0) }
        guard let first = words.first, words.count <= 12 else { return false }
        return asking.contains(first) || beginnings.contains { first.hasPrefix($0) } || pairs.contains(words.prefix(2).joined(separator: " "))
    }

    static func words(_ text: String) -> [String] {
        text.lowercased().replacing("ё", with: "е").split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static func set(_ text: String) -> Set<String> { Set(text.split(separator: " ").map(String.init)) }

    private static let fillers = set("""
    да нет ага угу так ну понятно ясно наверное хорошо ладно окей ок супер отлично точно верно конечно именно все вот а и э эм мм \
    хм спасибо правильно согласен согласна yes no ok okay right yeah yep sure hm hmm mm mhm uh um well so thanks great cool exactly
    """)
    /// What may stand before the question itself.
    private static let leads = set("а и ну так вот хорошо тогда and so well ok okay")
    private static let asking = set("""
    сравни кто кого кому кем что чего чему где куда откуда когда почему зачем отчего как какой какая какое какие каких какую каким каком \
    сколько ли чем чей можете можешь могли найди найдите покажи покажите напомни напомните посмотри посмотрите подскажи подскажите find what how why when where which who whom whose
    """)
    private static let beginnings = ["расскаж", "объясн", "опиш", "подел", "поясни", "назови", "перечисл", "сравните", "скажи", "explain", "describe", "compare"]
    private static let pairs: Set<String> = ["show me", "remind me", "tell me", "tell us", "walk me", "walk us", "could you", "can you", "would you", "do you", "did you", "have you", "are you"]
}
