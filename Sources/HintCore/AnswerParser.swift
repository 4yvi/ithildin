import Foundation

/// Makes a card of an answer while it is being written. It reads all of it anew with every piece, so it does not matter how
/// the text was cut.
public struct AnswerParser: Equatable, Sendable {
    private enum Part { case lead, point, example, source }

    static let longestLead = 240, longestPoint = 160

    public private(set) var body = CardBody()
    /// There is no answer. The body may hold the closest thing there was, and begins with it.
    public private(set) var isNone = false
    /// The numbers of the notes it names.
    public private(set) var sources: [Int] = []
    public private(set) var isGeneral = false
    private var text = "", isFinished = false
    private let length: HintLength

    public init(length: HintLength = .normal) { self.length = length }

    @discardableResult
    public mutating func feed(_ delta: String) -> CardBody {
        text += delta
        read()
        return body
    }

    /// Nothing more comes. The program writes the source itself.
    @discardableResult
    public mutating func finish() -> CardBody {
        isFinished = true
        read()
        return body
    }

    private mutating func read() {
        (body, isNone, sources, isGeneral) = (CardBody(), false, [], false)
        var lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        // The beginning of a line does not tell yet what will become of it.
        if !isFinished, let last = lines.last, Self.isUnclear(last) { lines.removeLast() }
        // Whatever it says before the answer is not for the card. Without any mark all of it is the answer, once that is certain.
        let first = lines.firstIndex { $0.hasPrefix("L:") || Self.isNo($0) }
        if first == nil && !isFinished { return }
        var part = Part.lead, source = "", points: [String] = []
        for line in lines[(first ?? 0)...] where !line.isEmpty {
            var rest = line[...]
            if let marked = Self.marked(line) {
                (part, rest) = marked
                if part == .point { points.append("") }
            }
            let bare = rest.replacing("**", with: "").replacing("`", with: "").trimmingCharacters(in: .whitespaces)
            // The numbers of the pieces mean nothing to the reader.
            let clean = part == .source ? bare : bare.replacing(/\s\[\d+(\s*,\s*\d+)*\]/, with: "")
            if body.isEmpty && points.isEmpty && part == .lead && Self.isNo(clean) {
                isNone = true
                part = .point
                continue
            }
            switch part {
            case .lead: body.lead = Self.joined(body.lead, clean)
            case .point: if points.isEmpty { points = [clean] } else { points[points.count - 1] = Self.joined(points[points.count - 1], clean) }
            case .example: body.example = Self.joined(body.example, clean)
            case .source: source = Self.joined(source, clean)
            }
        }
        body.lead = CleanText.cut(body.lead, to: Self.longestLead)
        body.points = points.filter { !$0.isEmpty }.prefix(length == .short ? 1 : 4).map { CleanText.cut($0, to: Self.longestPoint) }
        if isNone && body.lead.isEmpty && !body.points.isEmpty { body.lead = body.points.removeFirst() }
        body.example = length == .detailed ? CleanText.cut(body.example, to: Self.longestLead) : ""
        readSource(source)
    }

    /// Numbers or one word. Anything else names nothing.
    private mutating func readSource(_ source: String) {
        let source = source.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        isGeneral = source.lowercased() == "general"
        guard source.wholeMatch(of: /\[?\d+\]?(\s*,\s*\[?\d+\]?)*/) != nil else { return }
        for number in source.split(whereSeparator: { !$0.isNumber }).compactMap({ Int($0) }) where !sources.contains(number) { sources.append(number) }
    }

    private static func marked(_ line: String) -> (Part, Substring)? {
        for (mark, part) in [("L:", Part.lead), ("X:", .example), ("S:", .source), ("- ", .point), ("• ", .point)] where line.hasPrefix(mark) {
            return (part, line.dropFirst(mark.count))
        }
        return line.prefixMatch(of: /\d+[.)]\s/).map { (.point, line[$0.range.upperBound...]) }
    }

    private static func isNo(_ line: String) -> Bool { line.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)).uppercased() == "NONE" }

    private static func isUnclear(_ line: String) -> Bool {
        ["L", "X", "S", "-", "•"].contains(line) || line.wholeMatch(of: /\d+[.)]?/) != nil || (!line.isEmpty && "NONE".hasPrefix(line.uppercased()))
            || (line.hasPrefix("L:") && "NONE".hasPrefix(line.dropFirst(2).trimmingCharacters(in: .whitespaces).uppercased()))
    }

    private static func joined(_ first: String, _ second: String) -> String {
        first.isEmpty || second.isEmpty ? first + second : first + " " + second
    }
}

public enum SourceLine {
    /// Under the answer: "TASKS.md, 26 December". Not more than two files. The model only names numbers, so neither a file
    /// nor a day can be made up.
    public static func text(_ parser: AnswerParser, notes: [Int: NoteHit], isRussian: Bool, now: Date) -> String {
        text(parser.isGeneral ? [] : parser.sources, isGeneral: parser.isGeneral, notes: notes, isRussian: isRussian, now: now)
    }

    public static func text(_ sources: [Int], isGeneral: Bool, notes: [Int: NoteHit], isRussian: Bool, now: Date) -> String {
        var files: [NoteFile] = []
        for file in sources.compactMap({ notes[$0]?.file }) where !files.contains(where: { $0.path == file.path }) { files.append(file) }
        return ((isGeneral ? [isRussian ? "общие знания" : "general knowledge"] : []) + files.prefix(2).map { $0.label(isRussian: isRussian, now: now) }).joined(separator: "; ")
    }
}
