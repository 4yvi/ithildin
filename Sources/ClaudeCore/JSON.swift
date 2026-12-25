import Foundation

/// A JSON value that remembers the order of its keys and the exact text of its numbers. The settings of Claude Code
/// belong to somebody else: whatever we do not change has to be written back as it was.
public indirect enum JSON: Equatable, Sendable {
    public struct Member: Equatable, Sendable {
        public var key: String
        public var value: JSON

        public init(_ key: String, _ value: JSON) {
            self.key = key
            self.value = value
        }
    }

    public struct Problem: Error, Equatable {
        /// The byte it was found at.
        public var offset: Int
    }

    case null
    case bool(Bool)
    /// As it was written.
    case number(String)
    case string(String)
    case array([JSON])
    case object([Member])

    public init(_ data: Data) throws {
        self = try data.withUnsafeBytes { bytes in
            var reader = JSONReader(bytes: bytes.bindMemory(to: UInt8.self))
            return try reader.document()
        }
    }

    // MARK: - Looking inside

    /// The last one counts, as in JavaScript.
    public subscript(key: String) -> JSON? {
        guard case .object(let members) = self else { return nil }
        return members.last { $0.key == key }?.value
    }

    public var text: String? { if case .string(let text) = self { text } else { nil } }
    public var items: [JSON]? { if case .array(let items) = self { items } else { nil } }
    public var members: [Member]? { if case .object(let members) = self { members } else { nil } }
    public var integer: Int? { if case .number(let text) = self { Int(text) } else { nil } }

    /// Changes the value of a key where it stands, adds a new key at the end, removes it for nil.
    mutating func set(_ key: String, to value: JSON?) {
        guard case .object(var members) = self else { return }
        let index = members.lastIndex { $0.key == key }
        switch (index, value) {
        case (let index?, let value?): members[index].value = value
        case (nil, let value?): members.append(Member(key, value))
        case (_, nil): members.removeAll { $0.key == key }
        }
        self = .object(members)
    }

    // MARK: - Writing

    /// In one line.
    public var compact: String {
        var out = ""
        write(to: &out, indent: nil, depth: 0)
        return out
    }

    /// Every value on a line of its own, as `JSON.stringify(value, null, indent)` does it.
    public func pretty(indent: String) -> String {
        var out = ""
        write(to: &out, indent: indent, depth: 0)
        return out
    }

    private func write(to out: inout String, indent: String?, depth: Int) {
        func newLine(_ depth: Int) {
            guard let indent else { return }
            out += "\n" + String(repeating: indent, count: depth)
        }
        switch self {
        case .null: out += "null"
        case .bool(let value): out += value ? "true" : "false"
        case .number(let text): out += text
        case .string(let text): Self.quote(text, to: &out)
        case .array(let items):
            out += "["
            for (index, item) in items.enumerated() {
                if index > 0 { out += "," }
                newLine(depth + 1)
                item.write(to: &out, indent: indent, depth: depth + 1)
            }
            if !items.isEmpty { newLine(depth) }
            out += "]"
        case .object(let members):
            out += "{"
            for (index, member) in members.enumerated() {
                if index > 0 { out += "," }
                newLine(depth + 1)
                Self.quote(member.key, to: &out)
                out += indent == nil ? ":" : ": "
                member.value.write(to: &out, indent: indent, depth: depth + 1)
            }
            if !members.isEmpty { newLine(depth) }
            out += "}"
        }
    }

    private static func quote(_ text: String, to out: inout String) {
        out += "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{8}": out += "\\b"
            case "\u{C}": out += "\\f"
            case _ where scalar.value < 0x20:
                let digits = String(scalar.value, radix: 16)
                out += "\\u" + String(repeating: "0", count: 4 - digits.count) + digits
            default: out.unicodeScalars.append(scalar)
            }
        }
        out += "\""
    }
}

/// Strict: no comments, no commas at the end, nothing after the value.
private struct JSONReader {
    let bytes: UnsafeBufferPointer<UInt8>
    private var at = 0
    /// Deeper than anything real, and far from the end of the stack.
    private static let deepest = 200

    init(bytes: UnsafeBufferPointer<UInt8>) { self.bytes = bytes }

    private var next: UInt8? { at < bytes.count ? bytes[at] : nil }
    private var problem: JSON.Problem { JSON.Problem(offset: at) }

    mutating func document() throws -> JSON {
        let value = try value(depth: 0)
        skipSpace()
        if at != bytes.count { throw problem }
        return value
    }

    private mutating func skipSpace() {
        while let byte = next, byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09 { at += 1 }
    }

    private mutating func take(_ byte: UInt8) -> Bool {
        if next != byte { return false }
        at += 1
        return true
    }

    private mutating func value(depth: Int) throws -> JSON {
        if depth > Self.deepest { throw problem }
        skipSpace()
        switch next {
        case UInt8(ascii: "{"): return try object(depth: depth)
        case UInt8(ascii: "["): return try array(depth: depth)
        case UInt8(ascii: "\""): return .string(try string())
        case UInt8(ascii: "t"): return try word("true", .bool(true))
        case UInt8(ascii: "f"): return try word("false", .bool(false))
        case UInt8(ascii: "n"): return try word("null", .null)
        default: return try number()
        }
    }

    private mutating func word(_ word: StaticString, _ value: JSON) throws -> JSON {
        for index in 0..<word.utf8CodeUnitCount where !take(word.utf8Start[index]) { throw problem }
        return value
    }

    private mutating func object(depth: Int) throws -> JSON {
        at += 1
        var members: [JSON.Member] = []
        skipSpace()
        if take(UInt8(ascii: "}")) { return .object([]) }
        while true {
            skipSpace()
            if next != UInt8(ascii: "\"") { throw problem }
            let key = try string()
            skipSpace()
            if !take(UInt8(ascii: ":")) { throw problem }
            members.append(JSON.Member(key, try value(depth: depth + 1)))
            skipSpace()
            if take(UInt8(ascii: ",")) { continue }
            if take(UInt8(ascii: "}")) { return .object(members) }
            throw problem
        }
    }

    private mutating func array(depth: Int) throws -> JSON {
        at += 1
        var items: [JSON] = []
        skipSpace()
        if take(UInt8(ascii: "]")) { return .array([]) }
        while true {
            items.append(try value(depth: depth + 1))
            skipSpace()
            if take(UInt8(ascii: ",")) { continue }
            if take(UInt8(ascii: "]")) { return .array(items) }
            throw problem
        }
    }

    private mutating func digits() throws {
        let start = at
        while let byte = next, (0x30...0x39).contains(byte) { at += 1 }
        if at == start { throw problem }
    }

    private mutating func number() throws -> JSON {
        let start = at
        _ = take(UInt8(ascii: "-"))
        if !take(UInt8(ascii: "0")) { try digits() }
        if take(UInt8(ascii: ".")) { try digits() }
        if take(UInt8(ascii: "e")) || take(UInt8(ascii: "E")) {
            if !take(UInt8(ascii: "+")) { _ = take(UInt8(ascii: "-")) }
            try digits()
        }
        return .number(String(decoding: bytes[start..<at], as: UTF8.self))
    }

    private mutating func string() throws -> String {
        at += 1
        var text: [UInt8] = [], start = at
        while let byte = next {
            switch byte {
            case UInt8(ascii: "\""):
                text += bytes[start..<at]
                guard let string = String(validating: text, as: UTF8.self) else { throw problem }
                at += 1
                return string
            case UInt8(ascii: "\\"):
                text += bytes[start..<at]
                at += 1
                text += Array(String(try escaped()).utf8)
                start = at
            case 0..<0x20: throw problem
            default: at += 1
            }
        }
        throw problem
    }

    private mutating func escaped() throws -> Unicode.Scalar {
        guard let byte = next else { throw problem }
        at += 1
        switch byte {
        case UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "/"): return Unicode.Scalar(byte)
        case UInt8(ascii: "b"): return "\u{8}"
        case UInt8(ascii: "f"): return "\u{C}"
        case UInt8(ascii: "n"): return "\n"
        case UInt8(ascii: "r"): return "\r"
        case UInt8(ascii: "t"): return "\t"
        case UInt8(ascii: "u"):
            let first = try unit()
            if let scalar = Unicode.Scalar(first) { return scalar }
            // Half of a pair alone is not a character. It cannot be kept, so the whole text is refused.
            guard first < 0xDC00, take(UInt8(ascii: "\\")), take(UInt8(ascii: "u")) else { throw problem }
            let second = try unit()
            guard (0xDC00...0xDFFF).contains(second),
                  let scalar = Unicode.Scalar(0x10000 + (first - 0xD800) << 10 + (second - 0xDC00)) else { throw problem }
            return scalar
        default: throw problem
        }
    }

    private mutating func unit() throws -> UInt32 {
        guard at + 4 <= bytes.count else { throw problem }
        var value: UInt32 = 0
        for _ in 0..<4 {
            guard let digit = Character(Unicode.Scalar(bytes[at])).hexDigitValue else { throw problem }
            value = value * 16 + UInt32(digit)
            at += 1
        }
        return value
    }
}
