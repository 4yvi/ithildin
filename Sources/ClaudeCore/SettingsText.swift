import Foundation

/// The settings of somebody else as they are written, byte by byte. Things are put in and taken out in their places,
/// nothing around them is touched. What `append` has put in, `remove` takes out without a trace.
///
/// Only for text that has already been read as JSON: here nothing is checked any more.
struct SettingsText {
    struct Child {
        /// Of a member of an object.
        var key: String?
        /// With the key.
        var start: Int
        var value: Range<Int>
    }

    private(set) var bytes: [UInt8]
    /// Empty when everything stands in one line.
    private var newLine = ""
    private var step = "  "

    init(_ bytes: [UInt8]) {
        self.bytes = bytes
        let isEmpty = children(of: root).isEmpty, hasLines = (isEmpty ? bytes[...] : bytes[root]).contains(0x0A)
        let isWindows = zip(bytes, bytes.dropFirst()).contains { $0 == 0x0D && $1 == 0x0A }
        if hasLines || isEmpty { newLine = isWindows ? "\r\n" : "\n" }
        step = Self.step(of: bytes)
    }

    /// That of the first line that stands further in than the first one.
    private static func step(of bytes: [UInt8]) -> String {
        let lines = bytes.split(separator: 0x0A), first = lines.first?.prefix { $0 == 0x20 || $0 == 0x09 }.count ?? 0
        for line in lines.dropFirst() {
            let space = line.prefix { $0 == 0x20 || $0 == 0x09 }
            if space.count > first && space.count < line.count { return text(space.dropFirst(first)) }
        }
        return "  "
    }

    private static func text(_ bytes: ArraySlice<UInt8>) -> String { String(bytes: bytes, encoding: .utf8) ?? "" }

    // MARK: - Finding

    var root: Range<Int> {
        let start = skipSpace(0)
        return start..<skipValue(start)
    }

    func json(_ range: Range<Int>) -> JSON? { try? JSON(Data(bytes[range])) }

    /// Of an object or an array, none of anything else.
    func children(of container: Range<Int>) -> [Child] {
        let isObject = bytes[container.lowerBound] == UInt8(ascii: "{")
        guard isObject || bytes[container.lowerBound] == UInt8(ascii: "[") else { return [] }
        var children: [Child] = [], at = skipSpace(container.lowerBound + 1)
        while at < container.upperBound - 1 {
            let start = at
            var key: String?
            if isObject {
                at = skipValue(at)
                key = json(start..<at)?.text
                at = skipSpace(skipSpace(at) + 1)
            }
            let end = skipValue(at)
            children.append(Child(key: key, start: start, value: at..<end))
            at = skipSpace(end)
            if bytes[at] == UInt8(ascii: ",") { at = skipSpace(at + 1) }
        }
        return children
    }

    private static func isSpace(_ byte: UInt8) -> Bool { byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09 }

    private func skipSpace(_ start: Int) -> Int { bytes[start...].firstIndex { !Self.isSpace($0) } ?? bytes.count }

    private func skipString(_ start: Int) -> Int {
        var at = start + 1
        while bytes[at] != UInt8(ascii: "\"") { at += bytes[at] == UInt8(ascii: "\\") ? 2 : 1 }
        return at + 1
    }

    private func skipValue(_ start: Int) -> Int {
        var at = start, depth = 0
        while at < bytes.count {
            switch bytes[at] {
            case UInt8(ascii: "\""): at = skipString(at)
            case UInt8(ascii: "{"), UInt8(ascii: "["): (at, depth) = (at + 1, depth + 1)
            case UInt8(ascii: "}"), UInt8(ascii: "]"): (at, depth) = (at + 1, depth - 1)
            default:
                at += 1
                // A number or a word ends where something else begins.
                if depth == 0, at < bytes.count, !Self.isSpace(bytes[at]), !",]}".utf8.contains(bytes[at]) { continue }
            }
            if depth == 0 { return at }
        }
        return at
    }

    // MARK: - Changing

    /// Puts something at the end of an object or an array, in the way its neighbours stand.
    mutating func append(_ value: JSON, key: String? = nil, to container: Range<Int>) {
        let name = key.map { JSON.string($0).compact }
        func short() -> String { (name.map { $0 + ":" } ?? "") + value.compact }
        func long(_ indent: String) -> String {
            let text = (name.map { $0 + ": " } ?? "") + value.pretty(indent: step)
            return newLine + indent + text.replacing("\n", with: newLine + indent)
        }
        if let last = children(of: container).last {
            let line = lineStart(of: last.start), isFirstOnLine = bytes[line..<last.start].allSatisfy(Self.isSpace)
            let isLong = isFirstOnLine && line > container.lowerBound
            insert("," + (isLong ? long(Self.text(bytes[line..<last.start])) : short()), at: last.value.upperBound)
        } else if newLine.isEmpty {
            insert(short(), at: container.upperBound - 1)
        } else {
            let line = bytes[lineStart(of: container.lowerBound)...], indent = Self.text(line.prefix { $0 == 0x20 || $0 == 0x09 })
            // The space that was in there stays in front, `remove` finds it again.
            insert(long(indent + step) + newLine + indent, at: container.upperBound - 1)
        }
    }

    mutating func remove(_ index: Int, from container: Range<Int>) {
        let all = children(of: container), child = all[index]
        if index > 0 {
            bytes.removeSubrange(all[index - 1].value.upperBound..<child.value.upperBound)
        } else if all.count > 1 {
            bytes.removeSubrange(child.start..<all[1].start)
        } else {
            let inside = container.lowerBound + 1..<container.upperBound - 1
            var space = bytes[inside.lowerBound..<child.start]
            if let line = space.lastIndex(of: 0x0A) {
                space = space[..<line]
                if space.last == 0x0D { space.removeLast() }
            }
            bytes.replaceSubrange(inside, with: Array(space))
        }
    }

    private func lineStart(of place: Int) -> Int { bytes[..<place].lastIndex(of: 0x0A).map { $0 + 1 } ?? 0 }

    private mutating func insert(_ text: String, at place: Int) { bytes.insert(contentsOf: Array(text.utf8), at: place) }
}
