import Foundation
import Testing
@testable import CountryCore

private func parse(_ text: String, _ status: Int = 200) throws -> IPLookup {
    try ResponseParser.parse(data: Data(text.utf8), statusCode: status)
}

private func answer(_ code: String, _ ip: String = "203.0.113.42") -> String {
    #"{"status":"success","countryCode":"\#(code)","query":"\#(ip)"}"#
}

@Test func readsAnAnswer() throws {
    #expect(try parse(answer("DE")) == IPLookup(ip: "203.0.113.42", countryCode: "DE"))
    #expect(try parse(answer("nl", "2001:db8::1")) == IPLookup(ip: "2001:db8::1", countryCode: "NL"))
    for code in ["DEU", "", "U", "1A", "Ü", "Üb", "🇺🇸"] { #expect(try parse(answer(code)).countryCode == nil, "\(code)") }
    #expect(try parse(#"{"status":"success","query":"203.0.113.42"}"#).countryCode == nil)
}

@Test func refusesEverythingElse() {
    let bad: [(String, Int, LookupError)] = [
        (#"{"status":"fail"}"#, 200, .serviceReportedFailure), (#"{"status":"success","countryCode":"DE"}"#, 200, .invalidIP),
        ("<html>Log in</html>", 200, .malformedJSON), (answer("DE"), 500, .httpStatus(500)), (answer("DE"), 302, .httpStatus(302)),
        (answer("DE"), 429, .rateLimited)
    ]
    for (text, status, error) in bad { #expect(throws: error) { try parse(text, status) } }
    for ip in ["<script>alert(1)</script>", "fe80::1%en0", "203.0.113.42 ", "", String(repeating: "1", count: 99), "203.0.113.420"] {
        #expect(throws: LookupError.invalidIP, "\(ip)") { try parse(answer("DE", ip)) }
    }
}

@Test func onlyAnotherCountryIsNews() {
    let day = Date(timeIntervalSince1970: 1_800_000_000)
    var tracker = CountryTracker()
    func found(_ code: String?, _ ip: String, at now: Date) -> Bool { tracker.found(IPLookup(ip: ip, countryCode: code), now: now) }
    #expect(tracker.state == .unknown)
    // The first one, the same one, and another address in the same country.
    for ip in ["203.0.113.42", "203.0.113.42", "203.0.113.43"] {
        let isNews = found("NL", ip, at: day)
        #expect(!isNews && tracker.state == .known(code: "NL", ip: ip, previous: nil, changedAt: nil))
    }
    tracker.lost()
    #expect(tracker.state == .offline)
    let sameAfterLoss = found("NL", "203.0.113.42", at: day)
    #expect(!sameAfterLoss)
    // The network comes back somewhere else.
    tracker.lost()
    let moved = found("DE", "198.51.100.7", at: day), german = CountryState.known(code: "DE", ip: "198.51.100.7", previous: "NL", changedAt: day)
    #expect(moved && tracker.state == german)
    // An answer without a country forgets nothing.
    let nameless = found(nil, "198.51.100.7", at: day)
    #expect(!nameless && tracker.state == .unknown)
    let again = found("DE", "198.51.100.7", at: day.addingTimeInterval(60))
    #expect(!again && tracker.state == german)
    let home = found("NL", "203.0.113.42", at: day)
    #expect(home)
}

@Test func requestsKeepTheirDistance() {
    let now = Date(timeIntervalSince1970: 1000)
    func delay(_ ago: Double?) -> Double { RateLimiter.delay(lastStart: ago.map { now.addingTimeInterval(-$0) }, now: now, minGap: 2) }
    #expect(delay(nil) == 0 && delay(2) == 0 && delay(10) == 0 && delay(0.5) == 1.5)
    #expect(delay(-3600) == 2)
}
