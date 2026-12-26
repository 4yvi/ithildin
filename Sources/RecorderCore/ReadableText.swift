/// The text of a recording as it may be shown and copied: other people's words without anything that hides in them.
public enum ReadableText {
    /// Leaves out what cannot be seen or turns the direction of the text. Everything else stays as it is, lines too.
    public static func clean(_ raw: String) -> String {
        var text = String.UnicodeScalarView()
        text.reserveCapacity(raw.unicodeScalars.count)
        var previous: Unicode.Scalar?, isJoining = false
        for scalar in raw.unicodeScalars {
            if scalar.value == 0x200D {
                // Holds an emoji together. Between letters it only hides.
                isJoining = previous.map(isPartOfEmoji) ?? false
                continue
            }
            if isJoining && scalar.properties.isEmoji { text.append("\u{200D}") }
            isJoining = false
            if scalar.value == 0x2028 || scalar.value == 0x2029 {
                text.append("\n")
            } else if !isHidden(scalar) {
                text.append(scalar)
            }
            previous = scalar
        }
        return String(text)
    }

    /// The same in one line, for a title.
    public static func line(_ raw: String) -> String {
        clean(raw).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func isPartOfEmoji(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value == 0xFE0F || scalar.value > 0x7F && (scalar.properties.isEmoji || scalar.properties.isEmojiModifier)
    }

    private static func isHidden(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x20...0x7E, 0x0A, 0x0D, 0x09, 0x400...0x4FF: return false
        // How an emoji is drawn.
        case 0xFE0E, 0xFE0F: return false
        case 0x2800: return true
        default: break
        }
        let properties = scalar.properties
        return switch properties.generalCategory {
        case .control, .format, .privateUse, .surrogate, .unassigned: true
        default: properties.isDefaultIgnorableCodePoint
        }
    }
}
