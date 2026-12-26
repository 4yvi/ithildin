import Foundation
import SoundCore
import Testing
@testable import NotchCore

/// The rules with what they are asked about. The time goes on by hand.
private final class Ear {
    var rules = SoundRules(), settings = Settings(), now = 100.0, isOnCall = false

    func hears(_ found: Occasion..., after seconds: Double = 10) -> SoundAction? {
        now += seconds
        return rules.news(Set(found), isOnCall: isOnCall, settings: settings, at: now)
    }

    func records() -> Bool { rules.recordingBegins(settings: settings, at: now) }
}

@Test func onlyNewsAreHeard() {
    let ear = Ear()
    let first = Occasion(.ask, .claude, of: "a", detail: "1"), second = Occasion(.ask, .claude, of: "b", detail: "2")
    #expect(ear.hears(first) == .ask && ear.hears(first) == nil)
    // Another session asks. Then the first one is answered, and the other goes on in the terminal.
    #expect(ear.hears(first, second) == .ask && ear.hears(second) == nil)
    #expect(ear.hears(Occasion(.ask, .claude, of: "b")) == nil && ear.hears() == nil)
    #expect(ear.hears(Occasion(.ask, .claude, of: "b", detail: "3")) == .ask)
    // What is there at the start or after sleep is no news, not even later.
    ear.rules.settle(at: ear.now)
    let soon = Occasion(.soon, .cal, detail: "10:00")
    #expect(ear.hears(soon, after: 4) == nil && ear.hears(soon) == nil)
    #expect(ear.hears(Occasion(.soon, .cal, detail: "11:00")) == .soon)
}

@Test func oneEventIsHeardOnce() {
    let ear = Ear()
    let soon = Occasion(.soon, .cal, detail: "10:00"), last = Occasion(.last, .cal, detail: "10:00")
    #expect(ear.hears(soon) == .soon && ear.hears(last) == .last)
    // Joined in the last minute, and gone while something is dictated.
    #expect(ear.hears(soon) == nil && ear.hears() == nil && ear.hears(last) == nil)
    #expect(ear.hears(Occasion(.last, .cal, detail: "11:00")) == .last)
}

@Test func aQuestionWaitsForItsTurn() {
    let ear = Ear()
    let first = Occasion(.ask, .claude, of: "a", detail: "1"), second = Occasion(.ask, .claude, of: "b", detail: "2")
    #expect(ear.hears(first) == .ask && ear.rules.nextLook == nil)
    #expect(ear.hears(first, second, after: 2) == nil && ear.rules.nextLook == ear.now + 3)
    #expect(ear.hears(first, second, after: 3) == .ask && ear.rules.nextLook == nil)
    #expect(ear.hears(first, second) == nil)
    // Answered before its turn.
    let third = Occasion(.ask, .claude, of: "c", detail: "3"), fourth = Occasion(.ask, .claude, of: "d", detail: "4")
    #expect(ear.hears(third) == .ask && ear.hears(third, fourth, after: 1) == nil)
    #expect(ear.hears(third, after: 1) == nil && ear.rules.nextLook == nil && ear.hears(third) == nil)
    // It has come up during something more important.
    let last = Occasion(.last, .cal, detail: "10:00"), fifth = Occasion(.ask, .claude, of: "e", detail: "5")
    #expect(ear.hears(last) == .last && ear.hears(last, fifth, after: 0.1) == nil && ear.rules.nextLook != nil)
    #expect(ear.hears(last, fifth, after: 3) == .ask)
}

@Test func callsAreNotDisturbed() {
    let ear = Ear()
    ear.isOnCall = true
    let done = Occasion(.done, .claude, of: "a"), offer = Occasion(.offer, .meet)
    #expect(ear.hears(done) == nil && ear.hears(done, offer) == .offer)
    #expect(ear.records())
    // It is not made up for after the call.
    ear.isOnCall = false
    #expect(ear.hears(done) == nil)
}

@Test func oneSoundAtATimeAndNotTooOften() {
    let ear = Ear()
    let ask = Occasion(.ask, .claude, of: "a"), done = Occasion(.done, .claude, of: "b"), soon = Occasion(.soon, .cal)
    #expect(ear.hears(ask, done, soon) == .ask)
    // The less important one keeps silent while the other is heard, the more important one does not wait.
    #expect(ear.hears(after: 20) == nil && ear.hears(soon, after: 0) == .soon)
    #expect(ear.hears(soon, done, after: 0.1) == nil)
    #expect(ear.hears(soon, Occasion(.last, .cal), after: 0.1) == .last)
    // The same action once in five seconds.
    #expect(ear.hears(after: 10) == nil && ear.hears(done) == .done)
    #expect(ear.hears(done, Occasion(.done, .claude, of: "c"), after: 4) == nil)
    #expect(ear.hears(Occasion(.done, .claude, of: "d"), after: 2) == .done)
}

@Test func whatIsSwitchedOffIsNotHeard() {
    let ear = Ear()
    let ask = Occasion(.ask, .claude), flag = Occasion(.country, .flag)
    ear.settings.sounds[.ask].isOn = false
    #expect(ear.hears(ask) == nil)
    ear.settings.tellsAboutCountry = false
    #expect(ear.hears(flag) == nil)
    ear.settings.enabledParts.remove(.cal)
    #expect(ear.hears(Occasion(.soon, .cal)) == nil)
    ear.settings.sounds.isOn = false
    #expect(ear.hears(Occasion(.done, .claude)) == nil && !ear.records())
}

@Test func soundSettingsAreReadWithoutFailing() throws {
    func decode(_ json: String) throws -> Settings { try JSONDecoder().decode(Settings.self, from: Data(json.utf8)) }
    let usual = try decode(#"{"glow": 90}"#)
    #expect(usual.glow == 90 && usual.sounds == SoundSettings())
    #expect(usual.sounds.isOn && usual.sounds.theme == .wood && usual.sounds.volume == 50 && usual.sounds.pick(.ready) == SoundPick(.spark, .wood))
    #expect(try decode(#"{"sounds": 5, "glow": 90}"#) == usual)
    var expected = usual
    expected.sounds[.done] = SoundSettings.Choice(.door, .bowl, isOn: false)
    let mixed = """
    {"glow": 90, "sounds": {"on": "yes", "theme": "tuba", "vol": 900, "new": 1, "acts": {
    "ask": {"sound": "moo", "theme": "none"}, "done": {"on": false, "sound": "door", "theme": "bowl"}, "tea": {"on": false}, "soon": 3}}}
    """
    #expect(try decode(mixed) == expected)
    #expect(try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(expected)) == expected)
    var mixedUp = expected
    mixedUp.sounds.shuffle()
    #expect(Set(SoundAction.allCases.map { mixedUp.sounds[$0].sound }).count == SoundAction.allCases.count)
    for action in SoundAction.allCases { mixedUp.sounds[action].sound = expected.sounds[action].sound }
    #expect(mixedUp == expected)
}
