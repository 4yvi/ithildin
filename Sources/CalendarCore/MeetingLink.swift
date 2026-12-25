import Foundation

/// Where a meeting takes place online.
public struct MeetingLink: Equatable, Hashable, Sendable {
    public enum Service: String, Sendable {
        case zoom, meet, teams, other
    }

    public var url: URL
    public var service: Service

    public init(url: URL, service: Service) {
        self.url = url
        self.service = service
    }

    /// Without the scheme, to be read.
    public var text: String {
        let text = url.absoluteString
        return text.range(of: "://").map { String(text[$0.upperBound...]) } ?? text
    }

    /// Looks through the address, the place and the notes for a known service. An address of its own counts even when
    /// the service is not known.
    public static func find(url: String?, location: String?, notes: String?) -> MeetingLink? {
        for text in [url, location, notes].compactMap({ $0 }) {
            for candidate in addresses(in: text) {
                if let service = service(of: candidate) { return MeetingLink(url: candidate, service: service) }
            }
        }
        return url.flatMap { addresses(in: $0).first }.map { MeetingLink(url: $0, service: .other) }
    }

    private static func addresses(in text: String) -> [URL] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        return detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap(\.url)
            .filter { ["http", "https"].contains($0.scheme?.lowercased()) }
    }

    private static func service(of url: URL) -> Service? {
        guard let host = url.host()?.lowercased() else { return nil }
        func isAt(_ domain: String) -> Bool { host == domain || host.hasSuffix("." + domain) }
        let path = url.path()
        // Only addresses of calls: help pages and home pages are not.
        if isAt("zoom.us") || isAt("zoomgov.com") {
            return ["/j/", "/my/", "/w/", "/s/", "/wc/"].contains(where: path.hasPrefix) ? .zoom : nil
        }
        if host == "meet.google.com" { return path.count > 1 ? .meet : nil }
        if host == "teams.microsoft.com" { return path.hasPrefix("/l/meetup-join") || path.hasPrefix("/meet/") ? .teams : nil }
        if host == "teams.live.com" { return path.hasPrefix("/meet/") ? .teams : nil }
        return nil
    }
}
