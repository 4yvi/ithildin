import CountryCore
import Foundation
import IthildinKit
import Testing
@testable import Ithildin
@testable import NotchCore

private let dutch = IPLookup(ip: "203.0.113.42", countryCode: "NL"), german = IPLookup(ip: "198.51.100.7", countryCode: "DE")

/// The country with made-up answers. Nil is a failure of both services.
@MainActor
private final class Stage {
    let answer = Shared<IPLookup?>(dutch), asked = Shared(0), askedCountry = Shared<[String?]>([]), country: CountryService, states: LiveStates
    let running = Shared(false), told = Shared(0)
    /// While it is true, the question about the address stays on its way.
    let hangs = Shared(false)

    init(settings: NotchCore.Settings = Settings()) {
        let answer = answer, asked = asked, askedCountry = askedCountry, running = running, hangs = hangs, told = told
        let lookup = CountryLookup(
            usesNetwork: false,
            address: {
                asked.edit { $0 += 1 }
                let found = answer.value
                while hangs.value { await Task.yield() }
                return found?.ip
            },
            country: { ip in
                askedCountry.edit { $0.append(ip) }
                return ServiceAnswer(lookup: answer.value)
            }
        )
        let country = CountryService(
            lookup: lookup, programs: OtherPrograms(isRunning: { $0 == .flagSentry && running.value }, isInstalled: { _ in false }),
            settings: settings, delays: .init(between: 0.02, silent: 0.02, settle: 0, gap: 0, ownGap: 0)
        )
        self.country = country
        states = LiveStates(sources: [LiveStates.Source(states: { country.states }, expire: { _ in country.forgetNews() })])
        country.onChange = { told.edit { $0 += 1 } }
    }

    /// Some more answers: the first of them may have been on its way, and three failures are needed to be believed.
    func hear(_ new: IPLookup?) async throws {
        answer.value = new
        let before = asked.value
        try await until { self.asked.value >= before + 5 }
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
    let told = stage.told.value
    try await stage.hear(german)
    #expect(stage.states.active == [.idle] && stage.told.value == told)
    #expect(stage.askedCountry.value.compactMap { $0 } == [dutch.ip, "203.0.113.43", german.ip])
}

@MainActor
@Test func aChangeOfTheNetworkForgetsTheQuestionOnItsWay() async throws {
    let stage = Stage(), country = stage.country
    stage.hangs.value = true
    country.start()
    defer { country.stop() }
    try await until { stage.asked.value == 1 }
    stage.answer.value = german
    country.networkChanged(isOnline: true)
    // The next question does not wait for the old one.
    try await until { stage.asked.value == 2 }
    stage.hangs.value = false
    try await until { country.state != .unknown }
    try await stage.hear(german)
    #expect(country.state == .known(code: "DE", ip: german.ip, previous: nil, changedAt: nil))
}

@MainActor
@Test func aSleepingScreenAsksNobody() async throws {
    let stage = Stage(), country = stage.country
    country.start()
    defer { country.stop() }
    try await stage.hear(dutch)
    country.screenChanged(isAsleep: true)
    country.networkChanged(isOnline: true)
    try await Task.sleep(for: .milliseconds(50))
    let asked = stage.asked.value
    try await Task.sleep(for: .milliseconds(100))
    #expect(stage.asked.value == asked)
    country.screenChanged(isAsleep: false)
    try await until { stage.asked.value > asked }
}

@Test func connectionsAreKeptForTenSeconds() {
    let connections = Connections(), now = Date(timeIntervalSince1970: 1_800_000_000)
    let first = connections.current(now: now)
    #expect(connections.current(now: now + 9) === first)
    let second = connections.current(now: now + 10)
    #expect(second !== first)
    // The failure of an old one does not take the new one away.
    connections.drop(first)
    #expect(connections.current(now: now + 11) === second)
    connections.drop()
    #expect(connections.current(now: now + 11) !== second)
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

@Test func theQuestionsSayNothingAboutTheOwner() throws {
    let session = CountryLookup.configuration()
    let addresses = [
        CountryLookup.addressService: "https://api.ipify.org",
        CountryLookup.countryService(dutch.ip): "http://ip-api.com/json/203.0.113.42?fields=status,countryCode,query",
        CountryLookup.countryService(nil): "http://ip-api.com/json/?fields=status,countryCode,query"
    ]
    for (address, expected) in addresses {
        let request = try #require(CountryLookup.request(address))
        #expect(request.url?.absoluteString == expected && request.httpBody == nil && !request.httpShouldHandleCookies)
        #expect(request.allHTTPHeaderFields == ["User-Agent": "Ithildin", "Accept-Language": "en"])
    }
    #expect(session.httpCookieStorage == nil && session.urlCache == nil && session.urlCredentialStorage == nil)
}

/// The real services, only when they are asked for: `ITHILDIN_TEST_NETWORK=1`. Says nothing about the answer.
@Test(.enabled(if: ProcessInfo.processInfo.environment["ITHILDIN_TEST_NETWORK"] == "1"))
func theRealServicesAnswer() async throws {
    let lookup = CountryLookup.live(), ip = try #require(await lookup.address?())
    let isKnown = await lookup.country(ip).lookup?.countryCode != nil
    #expect(isKnown)
}
