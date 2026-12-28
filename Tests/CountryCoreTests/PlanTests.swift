import Foundation
import Testing
@testable import CountryCore

private let home = "203.0.113.42", away = "198.51.100.7", start = Date(timeIntervalSince1970: 1_800_000_000)

/// The plan with a clock of its own.
private struct Desk {
    var plan = CountryPlan(), now = start

    mutating func address(_ ip: String?, after seconds: Double = 1) -> CountryPlan.Question? {
        now += seconds
        return plan.receive(.address(ip), now: now)
    }

    mutating func country(_ code: String?, of ip: String, about asked: String? = nil, wait: Double? = nil) {
        let answer = ServiceAnswer(lookup: IPLookup(ip: ip, countryCode: code), wait: wait)
        _ = plan.receive(.country(of: asked ?? ip, answer), now: now)
    }

    mutating func own(_ answer: ServiceAnswer) { _ = plan.receive(.own(answer), now: now) }

    var code: String? {
        if case .known(let code, _, _, _) = plan.tracker.state { code } else { nil }
    }

    /// At home in the Netherlands.
    static func settled() -> Desk {
        var desk = Desk()
        _ = desk.address(home)
        desk.country("NL", of: home)
        return desk
    }
}

@Test func onlyANewAddressIsAskedAbout() {
    var desk = Desk()
    #expect(desk.plan.first == .address)
    let first = desk.address(home)
    desk.country("NL", of: home)
    let same = desk.address(home, after: 60)
    #expect(first == .country(of: home) && same == nil && desk.code == "NL" && !desk.plan.isNews)
    let other = desk.address(away)
    desk.country("DE", of: away)
    #expect(other == .country(of: away) && desk.code == "DE" && desk.plan.isNews)
    // Back to an address that is known already.
    let back = desk.address(home)
    #expect(back == nil && desk.code == "NL")
}

@Test func oldAddressesAreForgotten() {
    var desk = Desk.settled()
    for number in 1...CountryPlan.cacheSize {
        _ = desk.address("192.0.2.\(number)", after: 5)
        desk.country("DE", of: "192.0.2.\(number)")
    }
    let kept = desk.address("192.0.2.1", after: 5), forgotten = desk.address(home, after: 5)
    #expect(kept == nil && forgotten == .country(of: home))
}

@Test func anAnswerAboutAnotherAddressIsNotBelieved() {
    var desk = Desk.settled()
    _ = desk.address(away, after: 5)
    desk.country("FR", of: "192.0.2.1", about: away)
    #expect(desk.plan.tracker.state == .unknown)
    let tooSoon = desk.address(away, after: 0.4), again = desk.address(away, after: 0.1)
    #expect(tooSoon == nil && again == .country(of: away))
}

@Test func anAddressWithoutACountryIsAskedAboutOnceAMinute() {
    var desk = Desk()
    _ = desk.address(home)
    desk.country(nil, of: home)
    let soon = desk.address(home, after: 50), later = desk.address(home, after: 10)
    #expect(soon == nil && later == .country(of: home) && desk.plan.tracker.state == .unknown)
}

@Test func theLimitIsKeptAndTheAddressIsStillChecked() {
    var desk = Desk()
    _ = desk.address(home)
    desk.country("NL", of: home, wait: 40)
    let full = desk.address(away, after: 39)
    // The old country is not true any more, and the new one cannot be asked for yet.
    #expect(full == nil && desk.plan.tracker.state == .unknown)
    let missed = desk.address(nil, after: 0.5), open = desk.address(away, after: 0.5)
    #expect(missed == nil && open == .country(of: away))
}

@Test func aQuestionGivenUpHoldsTheNextOneUpForAMoment() {
    var desk = Desk.settled()
    let first = desk.address(away, after: 5)
    // The network changes once more before the answer.
    desk.plan.networkChanged(isOnline: true)
    let next = desk.address(away, after: 0.5)
    #expect(first == .country(of: away) && next == first)
}

@Test func noMoreThanTwentyQuestionsAMinute() {
    var desk = Desk(), questions = 0
    for number in 0..<59 {
        if desk.address("192.0.2.\(number)") == nil { continue }
        questions += 1
        desk.country("DE", of: "192.0.2.\(number)")
    }
    #expect(questions == CountryPlan.most && desk.plan.tracker.state == .unknown)
    let later = desk.address(away, after: 5)
    #expect(later == .country(of: away))
}

@Test func aClockPutBackHoldsNothingUp() {
    var desk = Desk()
    _ = desk.address(home)
    desk.country("NL", of: home, wait: 60)
    let next = desk.address(away, after: -3600)
    #expect(next == .country(of: away))
}

@Test func theNetworkIsLostAfterThreeFailures() {
    var desk = Desk.settled()
    for failure in 1...3 {
        #expect(desk.code == "NL")
        let next = desk.address(nil, after: 3)
        #expect(next == .own, "\(failure)")
        desk.own(ServiceAnswer())
    }
    #expect(desk.plan.tracker.state == .offline)
    let back = desk.address(home)
    #expect(back == nil && desk.code == "NL" && !desk.plan.isNews)
    // A service with too many questions is not a lost network.
    for _ in 1...5 {
        _ = desk.address(nil, after: 60)
        desk.own(ServiceAnswer(isBusy: true, wait: 1))
    }
    #expect(desk.code == "NL")
    desk.plan.networkChanged(isOnline: false)
    #expect(desk.plan.tracker.state == .offline)
}

@Test func theOtherServiceStandsIn() {
    var desk = Desk()
    let german = ServiceAnswer(lookup: IPLookup(ip: away, countryCode: "DE"))
    let next = desk.address(nil)
    desk.own(german)
    #expect(next == .own && desk.code == "DE" && desk.plan.isAddressSilent)
    // It may be reached by another way: one missed answer is no journey, three are.
    desk = .settled()
    for code in ["NL", "NL", "DE"] {
        _ = desk.address(nil, after: 3)
        desk.own(german)
        #expect(desk.code == code)
    }
    #expect(desk.plan.isNews)
}

@Test func readsTheLimit() {
    func answer(_ code: String, _ status: Int = 200, about ip: String? = nil, left: String? = nil, reset: String? = nil) -> ServiceAnswer {
        ResponseParser.answer(data: Data(code.utf8), statusCode: status, about: ip, left: left, reset: reset)
    }
    let good = #"{"status":"success","countryCode":"NL","query":"203.0.113.42"}"#, dutch = IPLookup(ip: home, countryCode: "NL")
    #expect(answer(good, about: home, left: "44", reset: "60") == ServiceAnswer(lookup: dutch))
    #expect(answer(good, left: "0", reset: "17") == ServiceAnswer(lookup: dutch, wait: 17))
    #expect(answer(good, about: away) == ServiceAnswer())
    #expect(answer("", 429) == ServiceAnswer(isBusy: true, wait: 60))
    #expect(answer("", 429, reset: "99999").wait == 120 && answer("", 429, reset: "-5").wait == 1)
    #expect(answer(#"{"status":"fail","query":"192.0.2.1"}"#, about: "192.0.2.1").lookup == IPLookup(ip: "192.0.2.1", countryCode: nil))
}

@Test func readsAnAddress() {
    func address(_ text: String, _ status: Int = 200) -> String? { ResponseParser.address(data: Data(text.utf8), statusCode: status) }
    #expect(address(home) == home && address(" \(home)\r\n") == home)
    #expect(address(home, 302) == nil && address("<html>") == nil && address("") == nil)
    #expect(address(home + String(repeating: " ", count: 99)) == nil)
}
