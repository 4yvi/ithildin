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

/// What came back from the service of the countries.
public struct ServiceAnswer: Equatable, Sendable {
    /// Nil when there is no answer to believe.
    public var lookup: IPLookup?
    /// It is there, but has had too many questions.
    public var isBusy: Bool
    /// Seconds until it may be asked again.
    public var wait: TimeInterval?

    public init(lookup: IPLookup? = nil, isBusy: Bool = false, wait: TimeInterval? = nil) {
        (self.lookup, self.isBusy, self.wait) = (lookup, isBusy, wait)
    }
}

/// The service of the countries is asked over plain HTTP, so anybody on the way may have written the answer. Every field is checked.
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

    /// An answer about `ip`, or about whoever has asked when that is nil. `left` and `reset` are the headers `X-Rl`, the
    /// questions that are left, and `X-Ttl`, the seconds until there are new ones.
    public static func answer(data: Data, statusCode: Int, about ip: String?, left: String?, reset: String?) -> ServiceAnswer {
        let isBusy = statusCode == 429
        var answer = ServiceAnswer(isBusy: isBusy)
        if isBusy || left.flatMap({ Int($0) }) == 0 {
            // Nobody on the way may stop the questions for long.
            answer.wait = min(120, max(1, reset.flatMap { Int($0) }.map(Double.init) ?? 60))
        }
        do {
            let found = try parse(data: data, statusCode: statusCode)
            if ip == nil || ip == found.ip { answer.lookup = found }
        } catch LookupError.serviceReportedFailure {
            // An address it knows nothing about, a private one for example.
            answer.lookup = ip.map { IPLookup(ip: $0, countryCode: nil) }
        } catch {}
        return answer
    }

    /// The service of the addresses answers with the address and nothing else.
    public static func address(data: Data, statusCode: Int) -> String? {
        guard statusCode == 200, data.count <= 64 else { return nil }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return isValidIP(text) ? text : nil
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
