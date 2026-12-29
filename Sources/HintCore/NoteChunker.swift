import Foundation

/// A piece of a note: a part under one heading.
public struct NoteChunk: Equatable, Sendable {
    /// From the outermost to the innermost.
    public var headings: [String]
    /// Counted from 1.
    public var line: Int
    public var text: String

    public init(headings: [String], line: Int, text: String) {
        self.headings = headings
        self.line = line
        self.text = text
    }
}

public enum NoteChunker {
    static let longest = 1200, shortest = 200

    public static func chunks(_ text: String, isMarkdown: Bool) -> [NoteChunk] {
        var maker = Maker()
        var chain: [(level: Int, name: String)] = [], fence: Character?
        for (index, raw) in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if isMarkdown {
                if let mark = line.first, mark == "`" || mark == "~", line.hasPrefix(String(repeating: mark, count: 3)) {
                    if fence == nil { fence = mark } else if fence == mark { fence = nil }
                } else if fence == nil, let heading = heading(line) {
                    chain.removeAll { $0.level >= heading.level }
                    chain.append(heading)
                    maker.begin(chain.map(\.name), title: line, line: index + 1)
                    continue
                }
            }
            maker.add(line, number: index + 1)
        }
        return maker.finish()
    }

    private static func heading(_ line: String) -> (level: Int, name: String)? {
        let level = line.prefix { $0 == "#" }.count
        guard (1...6).contains(level), line.dropFirst(level).first == " " else { return nil }
        let name = line.dropFirst(level).trimmingCharacters(in: CharacterSet(charactersIn: "# \t"))
        return name.isEmpty ? nil : (level, name)
    }

    private struct Maker {
        var chunks: [NoteChunk] = []
        private var headings: [String] = [], title = "", lines: [String] = [], first = 0, length = 0

        mutating func begin(_ headings: [String], title: String, line: Int) {
            close()
            (self.headings, self.title, first) = (headings, title, line)
        }

        mutating func add(_ line: String, number: Int) {
            if line.isEmpty {
                // Better at a gap than in the middle of a paragraph.
                if length > longest * 2 / 3 { close() } else if !lines.isEmpty { lines.append("") }
                return
            }
            for piece in pieces(line) {
                let count = piece.count
                if length + count + 1 > longest { close() }
                if lines.isEmpty && title.isEmpty { first = number }
                lines.append(piece)
                length += count + 1
            }
        }

        mutating func finish() -> [NoteChunk] {
            close()
            return chunks
        }

        private mutating func close() {
            defer { (lines, length, title) = ([], 0, "") }
            while lines.last?.isEmpty == true { lines.removeLast() }
            // A heading alone stays in the chain of those under it.
            if lines.isEmpty { return }
            let text = lines.joined(separator: "\n")
            if let last = chunks.last, min(last.text.count, text.count) < shortest,
               last.text.count + title.count + text.count + 2 <= longest {
                chunks[chunks.count - 1].text += (title.isEmpty ? "\n" : "\n\(title)\n") + text
            } else {
                chunks.append(NoteChunk(headings: headings, line: first, text: text))
            }
        }

        /// A line that is longer than a piece is cut between words.
        private func pieces(_ line: String) -> [String] {
            // Bytes are never fewer than letters, and cheaper to count.
            if line.utf8.count <= longest { return [line] }
            var pieces: [String] = [], rest = Substring(line)
            while let end = rest.index(rest.startIndex, offsetBy: longest - 1, limitedBy: rest.endIndex), end < rest.endIndex {
                let cut = rest[..<end].lastIndex(of: " ").flatMap { $0 > rest.startIndex ? $0 : nil } ?? end
                pieces.append(String(rest[..<cut]))
                rest = rest[cut...].drop { $0 == " " }
            }
            return rest.isEmpty ? pieces : pieces + [String(rest)]
        }
    }
}
