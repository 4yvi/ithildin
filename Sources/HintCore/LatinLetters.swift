/// How a Cyrillic word would be spelled in Latin letters. Speech recognition writes "АБСДЕ" for ABCDE and "кафка" for Kafka.
public enum LatinLetters {
    private static let sounds: [Character: String] = [
        "а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "е": "e", "ж": "zh", "з": "z", "и": "i", "й": "y", "к": "k", "л": "l", "м": "m",
        "н": "n", "о": "o", "п": "p", "р": "r", "с": "s", "т": "t", "у": "u", "ф": "f", "х": "h", "ц": "c", "ч": "ch", "ш": "sh", "щ": "sch",
        "ъ": "", "ы": "y", "ь": "", "э": "e", "ю": "yu", "я": "ya"
    ]
    /// Two Latin letters may sound the same.
    private static let others: [(letter: Character, sound: String)] = [("с", "c"), ("к", "c"), ("к", "q"), ("в", "w"), ("х", "x"), ("ж", "j"), ("й", "j"), ("у", "w")]

    /// A shorter word is like too many others.
    static let shortest = 4

    /// The likeliest first. None for a word with other letters than Cyrillic ones. Digits stay.
    public static func spellings(of word: String) -> [String] {
        let word = word.lowercased().replacing("ё", with: "е")
        guard word.count(where: \.isLetter) >= shortest, word.allSatisfy({ sounds[$0] != nil || ("0"..."9").contains($0) }) else { return [] }
        func spelled(_ letter: Character? = nil, _ sound: String = "") -> String {
            word.map { $0 == letter ? sound : sounds[$0] ?? String($0) }.joined()
        }
        return [spelled()] + others.filter { word.contains($0.letter) }.map { spelled($0.letter, $0.sound) }
    }
}
