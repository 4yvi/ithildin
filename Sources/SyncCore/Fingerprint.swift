import Foundation

/// What is in an event, as a number: enough to see that somebody has changed it, and nothing to be read out of it.
/// Servers rewrite what they are given, so white space, HTML and a link that has been dropped make no difference. The start is
/// looked at apart: it belongs to the key of the event.
struct Fingerprint: Codable, Equatable, Sendable {
    private var text: String
    private var link: String?

    init(_ event: CalendarEvent) {
        self.init([event.title, event.location, event.notes], event.start, event.end, isAllDay: event.isAllDay, isBusy: event.isBusy, event.url)
    }

    init(_ draft: EventDraft) {
        self.init([draft.title, draft.location, draft.notes], draft.start, draft.end, isAllDay: draft.isAllDay, isBusy: draft.isBusy, draft.url)
    }

    private init(_ texts: [String?], _ start: Date, _ end: Date, isAllDay: Bool, isBusy: Bool, _ url: URL?) {
        // The end of a whole day is its last second or the next midnight, and a day may have 23 hours.
        let length = end.timeIntervalSince(start) / (isAllDay ? 86400 : 60)
        text = fnv1a((texts.map(Self.plain) + [String(Int(length.rounded())), "\(isAllDay)", "\(isBusy)"]).joined(separator: "\u{1}"))
        link = url.map { fnv1a($0.absoluteString) }
    }

    /// The event still is what has been written. The link may have been lost on the way.
    func isKept(in event: Fingerprint) -> Bool { text == event.text && (event.link == nil || event.link == link) }

    /// The words are the same. A new link alone is no reason to write.
    func hasSameText(as other: Fingerprint) -> Bool { text == other.text }

    // The patterns are constants, so compiling them cannot fail.
    // swiftlint:disable:next force_try
    private static let tags = try! NSRegularExpression(
        pattern: "</?(html|html-blob|head|body|meta|p|br|div|span|a|b|i|u|strong|em|ul|ol|li|font|pre|table|tbody|tr|td)(\\s[^<>]*)?/?>",
        options: .caseInsensitive
    )
    private static let entities = [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&")]

    static func plain(_ text: String?) -> String {
        guard var text, !text.isEmpty else { return "" }
        if text.contains("<") { text = tags.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "") }
        if text.contains("&") { for (entity, letter) in entities { text = text.replacingOccurrences(of: entity, with: letter) } }
        return text.precomposedStringWithCanonicalMapping.components(separatedBy: .whitespacesAndNewlines).joined()
    }
}
