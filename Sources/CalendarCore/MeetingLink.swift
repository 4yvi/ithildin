import Foundation

/// Where a meeting takes place online.
public struct MeetingLink: Equatable, Hashable, Sendable {
    public enum Service: String, Sendable {
        case zoom, meet, teams, telemost, other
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

    /// False for a map of the place: there is nothing to join there.
    public var isCall: Bool {
        guard let host = url.host()?.lowercased() else { return true }
        let names = host.split(separator: "."), isGoogle = names.contains("google")
        if ["maps.apple.com", "maps.apple", "maps.app.goo.gl"].contains(host) || names.contains("2gis") { return false }
        if ["waze.com", "openstreetmap.org"].contains(where: { host == $0 || host.hasSuffix("." + $0) }) { return false }
        if (isGoogle || names.contains("yandex")) && names.first == "maps" { return false }
        return !(url.path().hasPrefix("/maps") && (isGoogle || names.contains("yandex") || host == "goo.gl"))
    }

    /// Looks through the address, the place and the notes for a known service. The address and the place count even when
    /// the service is not known: every company may have its own. Notes are full of other links.
    public static func find(url: String?, location: String?, notes: String?) -> MeetingLink? {
        for text in [url, location, notes].compactMap({ $0 }) {
            for candidate in addresses(in: text) {
                if let service = service(of: candidate) { return MeetingLink(url: candidate, service: service) }
            }
        }
        guard let found = [url, location].compactMap({ $0.flatMap { addresses(in: $0).first } }).first else { return nil }
        // Calendars cut a long place short, and the notes often have the whole address.
        let whole = notes.map(addresses)?.first { $0.absoluteString.hasPrefix(found.absoluteString) }
        return MeetingLink(url: whole ?? found, service: .other)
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
        if host.hasPrefix("telemost.yandex.") || host == "telemost.360.yandex.ru" { return path.hasPrefix("/j/") ? .telemost : nil }
        return nil
    }
}
