import Foundation

/// The little Markdown this app writes itself: `SummaryPrompt` and `TranscriptMerger`. Whatever it does not know stays in
/// the text as it was written. Links, pictures and HTML are among that on purpose: these are other people's words.
public enum Markdown {
    public struct Style: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let bold = Style(rawValue: 1), italic = Style(rawValue: 2), code = Style(rawValue: 4)
    }

    public struct Run: Equatable, Sendable {
        public var text: String
        public var style: Style

        public init(_ text: String, _ style: Style = []) { (self.text, self.style) = (text, style) }
    }

    public enum Marker: Equatable, Sendable {
        case bullet
        /// With its dot or bracket.
        case number(String)
        case check(Bool)
    }

    public enum Block: Equatable, Sendable {
        case heading(Int, [Run])
        case paragraph([Run])
        /// `level` counts from 0.
        case item(level: Int, Marker, [Run])
        case code(String)
        case rule
        /// A phrase of a transcript.
        case phrase(time: String, Speaker, name: String, text: String)
    }

    private enum Fence {
        case none
        case code([Substring])
        /// Language models like to put the whole answer into one.
        case wrapper
    }

    public static func blocks(_ text: String) -> [Block] {
        var blocks: [Block] = [], fence = Fence.none
        for line in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let word = fenceWord(line)
            switch fence {
            case .code(let lines):
                if word == "" {
                    blocks.append(.code(lines.joined(separator: "\n")))
                    fence = .none
                } else {
                    fence = .code(lines + [line])
                }
            case .wrapper where word == "": fence = .none
            case .none where word == "markdown" || word == "md": fence = .wrapper
            case .none where word == "": fence = .code([])
            // The word after the fence is a part of the text.
            case .none where word != nil: fence = .code([line.drop { $0 == " " || $0 == "`" }])
            default: if let block = block(line) { blocks.append(block) }
            }
        }
        if case .code(let lines) = fence { blocks.append(.code(lines.joined(separator: "\n"))) }
        return blocks
    }

    private static func fenceWord(_ line: Substring) -> String? {
        let text = line.trimmingCharacters(in: .whitespaces)
        guard text.hasPrefix("```") else { return nil }
        let word = text.dropFirst(3)
        return word.allSatisfy { $0.isLetter || $0.isNumber || "+#-_.".contains($0) } ? word.lowercased() : nil
    }

    // MARK: - One line

    private static func block(_ line: Substring) -> Block? {
        let text = line.drop { $0 == " " || $0 == "\t" }
        guard let first = text.first else { return nil }
        if first == "[", let phrase = phrase(text) { return phrase }
        if first == "#" {
            let marks = text.prefix { $0 == "#" }, rest = text.dropFirst(marks.count)
            if marks.count <= 6, rest.first == " " { return .heading(marks.count, runs(rest.drop { $0 == " " })) }
        }
        if "-*_".contains(first), text.count(where: { $0 == first }) >= 3, text.allSatisfy({ $0 == first || $0 == " " }) { return .rule }
        let indent = line[..<text.startIndex].reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }, level = min(4, indent / 2)
        if "-*+".contains(first), text.dropFirst().first == " " { return item(text.dropFirst(2).drop { $0 == " " }, level) }
        if first.isASCII && first.isNumber {
            let digits = text.prefix { $0.isASCII && $0.isNumber }, rest = text.dropFirst(digits.count)
            if digits.count < 10, let sign = rest.first, ".)".contains(sign), rest.dropFirst().first == " " {
                return .item(level: level, .number(digits + String(sign)), runs(rest.dropFirst(2).drop { $0 == " " }))
            }
        }
        return .paragraph(runs(text))
    }

    private static func item(_ text: Substring, _ level: Int) -> Block {
        for (sign, isDone) in [("[ ] ", false), ("[x] ", true), ("[X] ", true)] where text.hasPrefix(sign) {
            return .item(level: level, .check(isDone), runs(text.dropFirst(sign.count)))
        }
        return .item(level: level, .bullet, runs(text))
    }

    /// The names the app has given to the owner of the microphone, in both languages.
    private static let ownNames: Set<Substring> = ["Я", "Me"], otherNames: Set<Substring> = ["Собеседники", "Others"]

    /// `[00:12] Me: text`. The words are shown as they were heard, stars and all.
    private static func phrase(_ line: Substring) -> Block? {
        guard let close = line.firstIndex(of: "]") else { return nil }
        let time = line[line.index(after: line.startIndex)..<close], rest = line[line.index(after: close)...]
        guard (4...9).contains(time.count), time.contains(":"), time.allSatisfy({ $0 == ":" || $0.isASCII && $0.isNumber }),
              rest.first == " ", let colon = rest.firstIndex(of: ":") else { return nil }
        let name = rest[..<colon].dropFirst()
        guard ownNames.contains(name) || otherNames.contains(name) else { return nil }
        let text = rest[rest.index(after: colon)...].drop { $0 == " " }
        return .phrase(time: String(time), ownNames.contains(name) ? .me : .others, name: String(name), text: String(text))
    }

    // MARK: - Inside of a line

    private static let signs: [(sign: [Character], style: Style)] = [
        (["`"], .code), (["*", "*"], .bold), (["_", "_"], .bold), (["*"], .italic), (["_"], .italic)
    ]

    static func runs(_ text: some StringProtocol) -> [Run] {
        var found: [Run] = []
        parse(Array(text)[...], [], into: &found)
        return found
    }

    /// A sign without its other half is a letter like any other.
    private static func parse(_ text: ArraySlice<Character>, _ style: Style, into found: inout [Run]) {
        var plain: [Character] = [], index = text.startIndex, hopeless: Set<Int> = []
        func flush(_ found: inout [Run]) {
            if !plain.isEmpty { found.append(Run(String(plain), style)) }
            plain = []
        }
        search: while index < text.endIndex {
            guard "`*_".contains(text[index]) else {
                plain.append(text[index])
                index += 1
                continue
            }
            for (number, entry) in signs.enumerated() where !hopeless.contains(number) && !style.contains(entry.style) {
                let start = index + entry.sign.count
                guard text[index...].starts(with: entry.sign), opens(text, at: index, start, entry.sign) else { continue }
                guard let end = closing(text, from: start, entry.sign) else {
                    // Nothing further on in this line closes it either.
                    hopeless.insert(number)
                    continue
                }
                flush(&found)
                let inner = text[start..<end], newStyle = style.union(entry.style)
                if entry.style == .code { found.append(Run(String(inner), newStyle)) } else { parse(inner, newStyle, into: &found) }
                index = end + entry.sign.count
                continue search
            }
            // The whole row of signs, so that the second half of `**` is not taken for a beginning.
            let sign = text[index]
            while index < text.endIndex, text[index] == sign {
                plain.append(sign)
                index += 1
            }
        }
        flush(&found)
    }

    private static func isWord(_ character: Character) -> Bool { character.isLetter || character.isNumber }

    private static func opens(_ text: ArraySlice<Character>, at index: Int, _ start: Int, _ sign: [Character]) -> Bool {
        guard start < text.endIndex else { return false }
        if sign[0] == "`" { return true }
        if text[start].isWhitespace { return false }
        // snake_case is no emphasis.
        return sign[0] != "_" || index == text.startIndex || !isWord(text[index - 1])
    }

    private static func closing(_ text: ArraySlice<Character>, from start: Int, _ sign: [Character]) -> Int? {
        var index = start + 1
        while index + sign.count <= text.endIndex {
            guard text[index] == sign[0] else {
                index += 1
                continue
            }
            var end = index
            while end < text.endIndex, text[end] == sign[0] { end += 1 }
            let isLong = end - index >= sign.count && (sign[0] == "`" || sign.count == 2 || end - index != 2)
            let isAfterText = sign[0] == "`" || !text[index - 1].isWhitespace
            let isBeforeText = sign[0] == "_" && end < text.endIndex && isWord(text[end])
            // Of three stars the last two are the outer ones.
            if isLong && isAfterText && !isBeforeText { return end - sign.count }
            index = end
        }
        return nil
    }
}
