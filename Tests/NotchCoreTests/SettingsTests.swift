import Foundation
import HintCore
import IthildinKit
import LightCore
import Testing
@testable import NotchCore

private func decode(_ json: String) throws -> Settings { try JSONDecoder().decode(Settings.self, from: Data(json.utf8)) }

@Test func defaultsAreThoseOfTheMockup() throws {
    let data = try JSONEncoder().encode(Settings())
    var keys = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    // They have a page and tests of their own.
    #expect(keys.removeValue(forKey: "sounds") is [String: Any])
    #expect(keys.removeValue(forKey: "hints") is [String: Any])
    #expect((keys.removeValue(forKey: "keys") as? [String: Any])?.isEmpty == true)
    // Unlike the mockup, "under", the shade, and "on_mirror", the sync, are off, "open" is a click, and "cal" is the timeline.
    let expected: [String: Any] = [
        "lang": "en", "open": "click", "hint": "grow", "th": 1, "glow": 70, "zoom": 1, "fs": true, "login": true,
        "fx_all": "rays", "fx_states": [String: Any](),
        "reach": "e", "rnd": false, "speed": 100, "under": false, "on_claude": true, "on_meet": true, "on_cal": true,
        "on_mirror": false, "on_flag": true, "on_hint": true, "askopen": true, "quiet": true, "donefx": true, "cal": "tape", "job": true,
        "own": true, "warn": 15, "last": true, "offer": true, "askstop": true, "summ": true, "keep": 30, "folder": "", "asr": "whisper", "asrlang": "",
        "pers": "", "corp": "", "p2c": true, "c2p": true, "allday": true, "free": true, "block": "Busy", "excl": "",
        "blockset": false, "pause": false, "fnote": true, "fcol": true, "ftray": true
    ]
    #expect(NSDictionary(dictionary: keys) == NSDictionary(dictionary: expected))
}

@Test func settingsSurviveSaving() throws {
    var settings = Settings()
    settings.language = .ru
    settings.enabledParts = [.claude, .flag]
    settings.effects[.soon].burst = .effect(.comet)
    settings.effects[.last].burst = .off
    settings.effects[.rec] = .init(burst: .effect(.px), light: .blink)
    settings.thickness = 1.5
    settings.keepAudioDays = 0
    settings.calendarStyle = .city
    settings.excludedWords = "doctor, gift"
    settings.showsFlagInMenuBar = false
    (settings.speechModel, settings.speechLanguage) = (.apple, "ru_RU")
    #expect(try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(settings)) == settings)
}

@Test func brokenSettingsBecomeUsualOnes() throws {
    #expect(try decode("{}") == Settings())
    // Whoever had the sync on before it was off by default keeps it.
    var synced = try decode(#"{"on_mirror": true}"#)
    #expect(synced.enabledParts.contains(.mirror))
    synced.reset()
    #expect(synced.enabledParts.contains(.mirror) && !Settings().enabledParts.contains(.mirror))
    #expect(try decode("[1, 2]") == Settings())
    // The crabs on hover are gone.
    #expect(try decode(#"{"hint": "crabs"}"#) == Settings())
    let mixed = try decode(#"{"lang": "xx", "th": 7, "warn": "soon", "glow": 900, "speed": 60, "fx_cal": "none", "cal": "road", "asr": "tiny", "new": 1}"#)
    var expected = Settings()
    expected.speed = 60
    expected.calendarStyle = .road
    #expect(mixed == expected)
}

@Test func aStateMayHaveItsOwnFlash() {
    var settings = Settings()
    settings.effects[.ask].burst = .effect(.bolt)
    settings.effects[.begun].burst = .off
    #expect(settings.burst(of: .ask) == .bolt && settings.burst(of: .done) == .rays && settings.burst(of: .begun) == nil)
    // Some come without a flash until they get one.
    #expect(settings.burst(of: .call) == nil && settings.burstCount(of: .call) == 0)
    settings.effects[.call].burst = .effect(.tide)
    #expect(settings.burst(of: .call) == .tide && [.call, .done, .begun].map(settings.burstCount) == [1, 2, 0])
    // Chance is for the others.
    settings.picksRandomBurst = true
    #expect((0..<20).allSatisfy { _ in settings.burst(of: .ask) == .bolt })
    #expect(Set((0..<200).map { _ in settings.burst(of: .done) }).count > 5)
    settings.glow = 140
    settings.speed = 50
    #expect(settings.light(reduceMotion: true).glow == 2 && settings.light(reduceMotion: true).speed == 0.5)
}

/// Coworkers read the title of a block, so it follows the language until it is written by hand.
@Test func theLanguageTranslatesTheBlock() {
    var settings = Settings()
    settings.speak(.ru)
    #expect(settings.language == .ru && settings.blockTitle == "Занято")
    settings.blockTitle = "Занят"
    settings.speak(.en)
    #expect(settings.blockTitle == "Занят")
}

/// Nothing that deletes a sound, writes to a calendar or starts the app comes back with the looks.
@Test func resettingTouchesNoData() {
    var kept = Settings()
    (kept.personalCalendarID, kept.workCalendarID, kept.isSyncPaused) = ("a", "b", true)
    (kept.keepAudioDays, kept.recordingsFolder, kept.launchesAtLogin) = (0, "/records", false)
    (kept.mirrorsPersonalToWork, kept.skipsAllDay, kept.skipsFree, kept.excludedWords) = (false, false, false, "doctor")
    (kept.speechModel, kept.speechLanguage) = (.apple, "ru_RU")
    kept.enabledParts.remove(.mirror)
    kept.blockTitle = "Out"
    var settings = kept
    (settings.language, settings.glow, settings.calendarStyle, settings.warnMinutes) = (.ru, 10, .city, 5)
    settings.enabledParts.remove(.cal)
    settings.effects[.rec].light = .work(.crabs)
    settings.showsFlagInMenuBar = false
    settings.reset()
    #expect(settings == kept)

    var russian = Settings()
    russian.speak(.ru)
    russian.reset()
    #expect(russian == Settings())
}

/// Coworkers never see a block without a name.
@Test func anEmptyTitleOfTheBlockIsNotKept() throws {
    var settings = Settings()
    settings.speak(.ru)
    settings.blockTitle = "  "
    #expect(settings.blockName == "Занято")
    #expect(try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(settings)).blockTitle == "Занято")
    #expect(try decode(#"{"lang": "ru", "block": ""}"#).blockTitle == "Занято")
    settings.speak(.en)
    #expect(settings.blockTitle == "Busy")
    // There are blocks with it at work: neither the language nor the reset renames them, and it is kept in the file.
    settings.blockTitle = ""
    settings.keepsBlockTitle = true
    settings.speak(.ru)
    #expect(settings.blockTitle == "Busy")
    settings.reset()
    settings = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(settings))
    #expect(settings.blockTitle == "Busy" && settings.keepsBlockTitle)
}

@Test func findsCountriesInBothLanguages() {
    let list = CountryList.inOrder(.en)
    #expect(list.find("").count == 250)
    #expect(list.find("ger").map(\.name) == ["Algeria", "Germany", "Niger", "Nigeria"])
    #expect(list.find(" ГЕРМ ").map(\.id) == ["DE"] && list.find("zzz").isEmpty)
    #expect(CountryList.inOrder(.ru).find("germ").map(\.name) == ["Германия"])
}

@Test func hintsAreKept() throws {
    func decode(_ text: String) throws -> Settings { try JSONDecoder().decode(Settings.self, from: Data(text.utf8)) }
    let old = try decode(#"{"glow": 50}"#)
    #expect(old.hints == HintSettings() && old.enabledParts.contains(.hint))
    var settings = Settings()
    (settings.hints.mainFolder, settings.hints.glow) = ("/notes", 2)
    settings.enabledParts.remove(.hint)
    #expect(try decode(String(decoding: JSONEncoder().encode(settings), as: UTF8.self)) == settings)
    let spoilt = try decode(#"{"glow": 50, "hints": "rubbish"}"#)
    #expect(spoilt.hints == HintSettings() && spoilt.glow == 50)
    // The folders are not a look.
    settings.reset()
    #expect(settings.hints.mainFolder == "/notes" && settings.hints.glow == 0)
}
