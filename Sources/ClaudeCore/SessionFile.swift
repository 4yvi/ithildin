import Foundation

/// What a running Claude Code writes down about itself in `sessions/<pid>.json`. The form is its own affair and may change:
/// whatever is missing or strange is left out.
public struct SessionFile: Equatable, Sendable {
    public var pid: Int32
    public var session: String
    /// Given by Claude Code or by the owner. Nil when it is only made out of the folder.
    public var name: String?
    public var folder: String
    public var isBusy: Bool
    /// Not one the owner talks to.
    public var isBackground: Bool
    /// When it was last at work. Nil: not since its start.
    public var workedAt: Date?
    /// The program it runs in, as far as its parents tell.
    public var host: String?

    /// The first status is written a moment after the start.
    private static let startup = 5.0

    /// Nil when it says nothing about the process `pid`, which has begun at `begun`.
    public init?(_ json: JSON, pid: Int32, begun: Date) {
        guard let session = json["sessionId"]?.text, !session.isEmpty, json["pid"]?.integer.map({ $0 == Int(pid) }) ?? true,
              Self.isSame(json, begun: begun) else { return nil }
        (self.pid, self.session) = (pid, session)
        name = json["nameSource"]?.text == "derived" ? nil : json["name"]?.text.flatMap(ShownText.title)
        folder = ShownText.folder(json["cwd"]?.text ?? "")
        isBusy = json["status"]?.text == "busy"
        isBackground = json["kind"]?.text.map { $0 != "interactive" } ?? false
        let changed = Self.date(json["statusUpdatedAt"]), start = Self.date(json["startedAt"]) ?? begun
        workedAt = isBusy ? changed ?? Self.date(json["updatedAt"]) : changed.flatMap { $0.timeIntervalSince(start) > Self.startup ? $0 : nil }
    }

    // MARK: - Whose file it is

    /// Numbers of processes are used again, and a crash leaves its file behind.
    private static func isSame(_ json: JSON, begun: Date) -> Bool {
        if let date = date(json["procStart"]) { return abs(date.timeIntervalSince(begun)) <= 2 }
        if let date = json["procStart"]?.text.flatMap(plainDate) {
            // As `ps` writes it, without the time zone. That may have been another one than now.
            let quarters = date.timeIntervalSince(begun) / 900
            return abs(quarters) < 4 * 27 && abs(quarters - quarters.rounded()) * 900 <= 2
        }
        // In no form that is known. A process cannot be younger than its file.
        return date(json["startedAt"]).map { begun.timeIntervalSince($0) <= startup } ?? false
    }

    /// Milliseconds or seconds since 1970, or a text with a time zone. Nil for what cannot be a date of our days.
    private static func date(_ json: JSON?) -> Date? {
        if case .number(let text)? = json, let number = Double(text) {
            let seconds = number > 1e11 ? number / 1000 : number
            return (1e9..<1e10).contains(seconds) ? Date(timeIntervalSince1970: seconds) : nil
        }
        guard let text = json?.text else { return nil }
        return (try? Date(text, strategy: .iso8601)) ?? (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
    }

    /// "Fri Dec 25 12:18:00 2026", as if in Greenwich.
    private static func plainDate(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .gmt
        let words = text.split(separator: " ").joined(separator: " ")
        for format in ["EEE MMM d HH:mm:ss yyyy", "EEE d MMM HH:mm:ss yyyy"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: words) { return date }
        }
        return nil
    }
}

/// What a look at the file of one process has found.
public enum SessionReading: Equatable, Sendable {
    case file(SessionFile)
    /// Half written, or in a form that is not known.
    case unclear
    case none
}
