import Foundation

/// What is in an event, as a number: enough to see that somebody has changed it, and nothing to be read out of it.
/// Servers rewrite what they are given, so white space, HTML and a link that has been dropped make no difference. The start is
/// looked at apart: it belongs to the key of the event.
struct Fingerprint: Codable, Equatable, Sendable {
    private var text: String
    private var link: String?
    /// How the text was read. The first version, which knew fewer entities of HTML, has none. What is in a journal is compared
    /// by its own version, or untouched copies would look changed after an update of the app.
    private var version: Int?

    private static let current = 2

    init(_ event: CalendarEvent, version: Int? = current) {
        self.init(
            [event.title, event.location, event.notes], event.start, event.end, isAllDay: event.isAllDay, isBusy: event.isBusy, event.url, version
        )
    }

    init(_ draft: EventDraft, version: Int? = current) {
        self.init(
            [draft.title, draft.location, draft.notes], draft.start, draft.end, isAllDay: draft.isAllDay, isBusy: draft.isBusy, draft.url, version
        )
    }

    private init(_ texts: [String?], _ start: Date, _ end: Date, isAllDay: Bool, isBusy: Bool, _ url: URL?, _ version: Int?) {
        self.version = version
        // The end of a whole day is its last second or the next midnight, and a day may have 23 hours.
        let length = end.timeIntervalSince(start) / (isAllDay ? 86400 : 60)
        text = fnv1a((texts.map { Self.plain($0, version: version) } + [String(Int(length.rounded())), "\(isAllDay)", "\(isBusy)"]).joined(separator: "\u{1}"))
        link = url.map { fnv1a($0.absoluteString) }
    }

    /// The event still is what has been written. The link may have been lost on the way.
    func isKept(in event: CalendarEvent) -> Bool {
        let event = Fingerprint(event, version: version)
        return text == event.text && (event.link == nil || event.link == link)
    }

    func isSame(as draft: EventDraft) -> Bool { self == Fingerprint(draft, version: version) }

    // The patterns are constants, so compiling them cannot fail.
    // swiftlint:disable:next force_try
    private static let tags = try! NSRegularExpression(
        pattern: "</?(html|html-blob|head|body|meta|p|br|div|span|a|b|i|u|strong|em|ul|ol|li|font|pre|table|tbody|tr|td)(\\s[^<>]*)?/?>",
        options: .caseInsensitive
    )
    // swiftlint:disable:next force_try
    private static let entity = try! NSRegularExpression(pattern: "&(#[0-9]{1,7}|#[xX][0-9a-fA-F]{1,6}|nbsp|lt|gt|quot|apos|amp);")
    private static let letters = ["nbsp": " ", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "amp": "&"]
    private static let firstEntities = [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&")]

    private static func letter(_ name: String) -> String? {
        guard name.hasPrefix("#") else { return letters[name] }
        let digits = name.dropFirst(), isHex = digits.first == "x" || digits.first == "X"
        return UInt32(isHex ? digits.dropFirst() : digits, radix: isHex ? 16 : 10).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
    }

    /// Every entity once: what comes out of it is not read again.
    private static func decoded(_ text: String) -> String {
        var new = text
        for match in entity.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let name = Range(match.range(at: 1), in: text), let letter = letter(String(text[name])),
                  let place = Range(match.range, in: new) else { continue }
            new.replaceSubrange(place, with: letter)
        }
        return new
    }

    private static func plain(_ text: String?, version: Int?) -> String {
        guard var text, !text.isEmpty else { return "" }
        if text.contains("<") { text = tags.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "") }
        if text.contains("&") {
            text = version == nil
                ? firstEntities.reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1) } : decoded(text)
        }
        return text.precomposedStringWithCanonicalMapping.components(separatedBy: .whitespacesAndNewlines).joined()
    }
}
