import Foundation

/// Somebody else's text made safe to decide upon: nothing in it is invisible, and what is left out is counted.
public struct ShownText: Equatable, Sendable {
    public var text: String
    /// Characters that are not in `text`.
    public var hidden: Int

    public static let longest = 600, mostLines = 10

    public init(_ raw: String, longest: Int = ShownText.longest, mostLines: Int = ShownText.mostLines) {
        let all = Array(raw.unicodeScalars)
        var text = "", length = 0, lines = 1, index = 0
        while index < all.count {
            let scalar = all[index]
            var piece = Self.visible(scalar), taken = 1
            if scalar == " " || scalar == "\t" {
                // A long gap would push the rest out of sight.
                while index + taken < all.count, all[index + taken] == " " || all[index + taken] == "\t" { taken += 1 }
                piece = taken > 8 ? " ␣×\(taken) " : String(String.UnicodeScalarView(all[index..<index + taken]))
            }
            if scalar == "\n" { lines += 1 }
            length += piece.unicodeScalars.count
            if length > longest || lines > mostLines { break }
            text += piece
            index += taken
        }
        self.text = text
        hidden = all.count - index
    }

    private static func visible(_ scalar: Unicode.Scalar) -> String {
        if scalar == "\n" || scalar == " " { return String(scalar) }
        let properties = scalar.properties
        let isInvisible = switch properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator, .spaceSeparator, .privateUse, .surrogate, .unassigned: true
        default: properties.isDefaultIgnorableCodePoint || scalar.value == 0x2800
        }
        return isInvisible ? "\\u{" + String(scalar.value, radix: 16, uppercase: true) + "}" : String(scalar)
    }

    /// The name of a session, in one line. Nil when there is nothing in it.
    static func title(_ raw: String) -> String? {
        let line = name(raw.trimmingCharacters(in: .whitespacesAndNewlines), longest: 80)
        return line.isEmpty ? nil : line
    }

    /// The last part of a path.
    static func folder(_ path: String) -> String { name(path.split(separator: "/").last.map(String.init) ?? "Claude Code") }

    /// One short line, for names. The middle gives way.
    static func name(_ raw: String, longest: Int = 40) -> String {
        let line = ShownText(raw.replacing("\n", with: " "), longest: 400, mostLines: 1).text
        if line.count <= longest { return line }
        return line.prefix(longest / 2) + "…" + line.suffix(longest / 2 - 1)
    }
}
