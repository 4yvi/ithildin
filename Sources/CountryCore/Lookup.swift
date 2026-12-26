import Foundation
import Network

/// A checked answer of the service, safe to be shown.
public struct IPLookup: Equatable, Sendable {
    public var ip: String
    /// Two letters in upper case. Nil when the service does not know the country.
    public var countryCode: String?

    public init(ip: String, countryCode: String?) {
        self.ip = ip
        self.countryCode = countryCode
    }
}

public enum LookupError: Error, Equatable {
    case httpStatus(Int)
    case rateLimited, serviceReportedFailure, invalidIP, malformedJSON
}

/// The service is asked over plain HTTP, so anybody on the way may have written the answer. Every field is checked.
public enum ResponseParser {
    private struct Answer: Decodable {
        var status: String
        var countryCode: String?
        var query: String?
    }

    public static func parse(data: Data, statusCode: Int) throws -> IPLookup {
        guard statusCode == 200 else { throw statusCode == 429 ? LookupError.rateLimited : LookupError.httpStatus(statusCode) }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw LookupError.malformedJSON }
        guard answer.status == "success" else { throw LookupError.serviceReportedFailure }
        guard let ip = answer.query, isValidIP(ip) else { throw LookupError.invalidIP }
        return IPLookup(ip: ip, countryCode: answer.countryCode.flatMap { isValidCountryCode($0) ? $0.uppercased() : nil })
    }

    /// The parser of the system alone would also take the name of an interface after a `%`, with anything in it.
    public static func isValidIP(_ text: String) -> Bool {
        let known = Set("0123456789abcdefABCDEF:.".utf8)
        guard text.utf8.count <= 45, text.utf8.allSatisfy(known.contains) else { return false }
        return IPv4Address(text) != nil || IPv6Address(text) != nil
    }

    public static func isValidCountryCode(_ code: String) -> Bool {
        code.utf8.count == 2 && code.utf8.allSatisfy { (65...90).contains($0) || (97...122).contains($0) }
    }
}

public enum RateLimiter {
    /// Seconds to wait before the next request is allowed (0 if it can start now).
    public static func delay(lastStart: Date?, now: Date, minGap: TimeInterval) -> TimeInterval {
        guard let lastStart else { return 0 }
        // A clock that was put back must not stop the requests.
        return min(minGap, max(0, minGap - now.timeIntervalSince(lastStart)))
    }
}
