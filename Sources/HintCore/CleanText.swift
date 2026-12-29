import Foundation

/// Text of somebody else on its way into a message, where tags divide the parts.
enum CleanText {
    /// Without signs nobody sees and without the end of any tag.
    static func inside(_ text: String) -> String {
        var clean = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            let isHidden = scalar.properties.isDefaultIgnorableCodePoint || (scalar.properties.generalCategory == .control && scalar != "\n" && scalar != "\t")
            if !isHidden { clean.append(scalar) }
        }
        // After the hidden ones have gone: they could stand in between. No tag begins here, and no piece of a note but ours has a number.
        return String(clean).replacing(/<(?=[\/A-Za-z!?])/, with: "\u{2039}")
            .replacing(/^([ \t]*)\[(\d+)\]/.anchorsMatchLineEndings()) { "\($0.1)(\($0.2))" }
    }

    /// Not longer than this, cut between words.
    static func cut(_ text: String, to longest: Int) -> String {
        guard let end = text.index(text.startIndex, offsetBy: longest, limitedBy: text.endIndex), end < text.endIndex else { return text }
        let start = text[..<text.index(before: end)]
        let words = start.lastIndex(of: " ").map { start[..<$0] } ?? start
        return words.trimmingCharacters(in: .whitespaces.union(.punctuationCharacters)) + "…"
    }
}
