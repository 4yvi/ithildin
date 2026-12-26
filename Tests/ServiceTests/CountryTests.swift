import CountryCore
import Foundation
import IthildinKit
import Testing
@testable import Ithildin
@testable import NotchCore

private let dutch = IPLookup(ip: "203.0.113.42", countryCode: "NL"), german = IPLookup(ip: "198.51.100.7", countryCode: "DE")

/// The country with made-up answers. Nil is a failure.
@MainActor
private final class Stage {
    let answer = Shared<IPLookup?>(dutch), asked = Shared(0), country: CountryService, states: LiveStates, running = Shared(false)

    init(settings: NotchCore.Settings = Settings()) {
        let answer = answer, asked = asked, running = running
        let lookup = CountryLookup(usesNetwork: false) {
            asked.edit { $0 += 1 }
            guard let found = answer.value else { throw LookupError.malformedJSON }
            return found
        }
        let country = CountryService(
            lookup: lookup, programs: OtherPrograms(isRunning: { $0 == .flagSentry && running.value }, isInstalled: { _ in false }),
            settings: settings, delays: .init(between: 0.02, settle: 0, gap: 0)
        )
        self.country = country
        states = LiveStates(sources: [LiveStates.Source(states: { country.states }, expire: { _ in country.forgetNews() })])
    }

    /// Two more answers: the first of them may have been on its way.
    func hear(_ new: IPLookup?) async throws {
        answer.value = new
        let before = asked.value
        try await until { self.asked.value >= before + 3 }
    }
}

@MainActor
@Test func aNewCountryIsNewsAndALostNetworkIsNot() async throws {
    let stage = Stage(), country = stage.country
    country.start()
    defer { country.stop() }
    try await stage.hear(dutch)
    #expect(country.state == .known(code: "NL", ip: dutch.ip, previous: nil, changedAt: nil) && stage.states.active == [.idle])
    try await stage.hear(nil)
    #expect(country.state == .offline && stage.states.active == [.idle])
    try await stage.hear(dutch)
    #expect(stage.states.active == [.idle])
    // Another address is not another country.
    try await stage.hear(IPLookup(ip: "203.0.113.43", countryCode: "NL"))
    #expect(stage.states.active == [.idle])
    try await stage.hear(german)
    #expect(stage.states.active == [.flag])
    var services = NoServices.make()
    services.country = country
    var settings = NotchCore.Settings()
    let content = ContentBuilder(services: services, settings: settings).content(of: .flag)
    #expect(content.title == "Germany" && content.detail == "Was: Netherlands. Address 198.51.100.7" && content.lightColors?.count ?? 0 > 1)
    settings.lightsInFlagColors = false
    #expect(ContentBuilder(services: services, settings: settings).content(of: .flag).lightColors?.count == 1)
    // Seen, and the next answers do not bring it back.
    country.forgetNews()
    try await stage.hear(german)
    #expect(stage.states.active == [.idle])
}

@MainActor
@Test func withoutANetworkNobodyIsAsked() async throws {
    let stage = Stage(), country = stage.country
    country.start()
    defer { country.stop() }
    try await stage.hear(dutch)
    country.networkChanged(isOnline: false)
    #expect(country.state == .offline)
    try await Task.sleep(for: .milliseconds(50))
    let asked = stage.asked.value
    try await Task.sleep(for: .milliseconds(150))
    #expect(stage.asked.value == asked && country.state == .offline)
    country.networkChanged(isOnline: true)
    try await until { country.state == .known(code: "NL", ip: dutch.ip, previous: nil, changedAt: nil) }
    #expect(stage.states.active == [.idle])
}

@MainActor
@Test func aPartThatIsOffAsksNobody() async throws {
    var settings = NotchCore.Settings()
    settings.enabledParts.remove(.flag)
    let stage = Stage(settings: settings)
    stage.country.start()
    defer { stage.country.stop() }
    try await Task.sleep(for: .milliseconds(100))
    #expect(stage.asked.value == 0 && stage.country.state == .unknown)
    stage.country.settings.enabledParts.insert(.flag)
    try await stage.hear(dutch)
    stage.country.settings.enabledParts.remove(.flag)
    try await Task.sleep(for: .milliseconds(50))
    let asked = stage.asked.value
    try await Task.sleep(for: .milliseconds(100))
    #expect(stage.asked.value == asked)
}

@MainActor
@Test func flagSentryIsOnlyMentioned() {
    let stage = Stage()
    #expect(stage.country.otherProgram == nil)
    stage.running.value = true
    #expect(stage.country.otherProgram == "FlagSentry")
}

@Test func theQuestionSaysNothingAboutTheOwner() throws {
    let request = try #require(CountryLookup.request()), session = CountryLookup.configuration()
    #expect(request.url?.absoluteString == "http://ip-api.com/json/?fields=status,countryCode,query" && request.httpBody == nil)
    #expect(request.allHTTPHeaderFields == ["User-Agent": "Ithildin", "Accept-Language": "en"])
    #expect(!request.httpShouldHandleCookies && session.httpCookieStorage == nil && session.urlCache == nil && session.urlCredentialStorage == nil)
}

/// The real service, only when it is asked for: `ITHILDIN_TEST_NETWORK=1`. Says nothing about the answer.
@Test(.enabled(if: ProcessInfo.processInfo.environment["ITHILDIN_TEST_NETWORK"] == "1"))
func theRealServiceAnswers() async throws {
    let isKnown = try await CountryLookup.live().ask().countryCode != nil
    #expect(isKnown)
}
