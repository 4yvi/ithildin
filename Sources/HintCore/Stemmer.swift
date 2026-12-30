import Foundation

/// Words of a text brought to one form. Rough on purpose: a question and a note go through the same code, so it only
/// matters that both come out alike.
public enum Stemmer {
    /// The words worth looking for, in their order, repeated ones too.
    public static func terms(_ text: String) -> [String] { words(text).compactMap(term) }

    /// Nil for a word that says nothing.
    static func term(_ word: String) -> String? { stopWords.contains(word) ? nil : stem(word) }

    /// Lower case, `ё` as `е`, cut at everything that is neither a letter nor a digit.
    public static func words(_ text: String) -> [String] {
        var words: [String] = [], word = String.UnicodeScalarView()
        func finish() {
            // A single letter is no word, a single digit may be a number of something.
            if word.count > 1 || word.first.map({ (0x30...0x39).contains($0.value) }) == true { words.append(String(word)) }
            word.removeAll(keepingCapacity: true)
        }
        // Names of files come with their letters taken apart.
        for scalar in text.precomposedStringWithCanonicalMapping.unicodeScalars {
            switch scalar.value {
            case 0x30...0x39, 0x61...0x7A, 0x430...0x44F: word.append(scalar)
            case 0x41...0x5A, 0x410...0x42F: word.append(Unicode.Scalar(scalar.value + 32) ?? scalar)
            case 0x401, 0x451: word.append("е")
            case 0..<0x80: finish()
            default:
                if scalar.properties.isAlphabetic { word.append(contentsOf: scalar.properties.lowercaseMapping.unicodeScalars) } else { finish() }
            }
        }
        finish()
        return words
    }

    /// Without its longest known ending, if three letters stay.
    static func stem(_ word: String) -> String {
        let stem = cut(word)
        // "Нужен" and "нужны" are one word.
        return stem.hasSuffix("жен") ? stem.dropLast(2) + "н" : stem
    }

    private static func cut(_ word: String) -> String {
        guard let last = word.unicodeScalars.last?.value else { return word }
        let endings: [[Unicode.Scalar]] = switch last {
        case 0x430...0x44F: russian
        case 0x61...0x7A: english
        default: []
        }
        let scalars = Array(word.unicodeScalars)
        guard let ending = endings.first(where: { scalars.count >= $0.count + 3 && scalars.suffix($0.count).elementsEqual($0) }) else { return word }
        var stem = String.UnicodeScalarView()
        stem.append(contentsOf: scalars.dropLast(ending.count))
        return String(stem)
    }

    private static func endings(_ text: String) -> [[Unicode.Scalar]] {
        text.split(separator: " ").map { Array($0.unicodeScalars) }.sorted { $0.count > $1.count }
    }

    private static let russian = endings("""
    иями ями ами ого его ому ему ыми ими ией иях иям ием ах ях ов ев ей ой ий ый ая яя ое ее ые ие ых их ым им ом ем ам ям ую юю \
    ешь ете ишь ите ают яют уют ает яет ует ет ут ют ит ат ят ала али ило ила или ыла ыли ал ял ил ыл ться тся ать ять ить еть \
    ию ия ии ть а я о е ы и у ю ь й
    """)
    private static let english = endings("ings ing ies ied es ed s e y")

    static let stopWords = Set("""
    а без более бы был была были было быть в вам вас ваш ваша ваше ваши весь во вот все всего всех всю вы где да даже для до его ее \
    если есть еще же за здесь и из или им их к как какая какие каких какой какую когда кто ли либо лишь между меня мне много может \
    можете можно мой моя мы на над надо нам нас наш наша наше наши не него нее нет ни них но ну о об однако он она они оно от очень \
    по под пока после потом потому почему при про просто раз расскажите расскажи с сам свое свой себя сейчас сколько со так также \
    такая такие такой там те тебя тем то тогда того тоже той только том тот ту тут ты у уже хотя чего чем через что чтобы эта эти \
    это этого этой этом этот эту я давайте объясните опишите зачем могли мог нибудь \
    a about an and any are as at be been but by can could did do does for from had has have he her his how i if in into is it its \
    just me my no not of on or our please she should so some tell than that the their them then there these they this those to us \
    was we were what when where which who whom why will with would you your explain describe
    """.split(separator: " ").map(String.init))
}
