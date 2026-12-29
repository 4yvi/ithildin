import Foundation
import IthildinKit
import LightCore
import Testing
@testable import NotchCore

private func decode(_ json: String) throws -> Settings { try JSONDecoder().decode(Settings.self, from: Data(json.utf8)) }

/// A flash used to belong to a part, and the only light to choose was that of work.
@Test func olderSettingsGoToTheStates() throws {
    let old = #""fx_all": "line", "fx_claude": "comet", "fx_cal": "", "fx_meet": "tide", "fx_mirror": "moon", "fx_flag": 5, "wk": "crabs""#
    let settings = try decode("{\(old)}")
    #expect([StateID.ask, .done, .err].allSatisfy { settings.burst(of: $0) == .comet })
    #expect([StateID.offer, .rec, .stop, .ready].allSatisfy { settings.burst(of: $0) == .tide })
    #expect([StateID.soon, .last, .begun, .also, .synced, .flag].allSatisfy { settings.effects[$0] == .init() && settings.burst(of: $0) == .line })
    // These have never flashed.
    #expect([StateID.work, .call, .trans, .sync].allSatisfy { settings.burstCount(of: $0) == 0 })
    #expect(StateID.allCases.filter { settings.effects[$0].light != nil } == [.work, .trans, .sync])
    #expect(settings.effects[.sync].light == .work(.crabs))
    // Once kept in the new way the old keys mean nothing, also after everything was put back.
    #expect(try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(settings)) == settings)
    #expect(try decode("{\(old), \"fx_states\": {}}").effects == EffectSettings())
    #expect(try decode(#"{"wk": "spark"}"#) == Settings())
    // Chance was stronger than the parts.
    let random = try decode("{\(old), \"rnd\": true}")
    #expect(StateID.allCases.allSatisfy { random.effects[$0].burst == nil } && random.effects[.work].light == .work(.crabs))
}

@Test func unknownEffectsLeaveTheOthersAlone() throws {
    let states = #"{"rec": {"light": "dash", "burst": "moon"}, "ask": 3, "err": {"light": 1, "burst": "off"}, "lunch": {"light": "dash"}}"#
    var expected = Settings()
    expected.glow = 90
    expected.effects[.rec].light = .work(.dash)
    expected.effects[.err].burst = .off
    #expect(try decode("{\"fx_states\": \(states), \"glow\": 90}") == expected)
}

@Test func coloursAreKeptAndRubbishIsNot() throws {
    var settings = Settings()
    // Nothing but a colour is enough to be remembered.
    settings.effects[.flag].burstColor = Palette.violet
    settings.effects[.rec] = .init(light: .blink, burstColor: Palette.ice, lightColor: RGBA(hex: 0x0a00ff))
    let data = try JSONEncoder().encode(settings)
    #expect(try JSONDecoder().decode(Settings.self, from: data) == settings)
    #expect(String(decoding: data, as: UTF8.self).contains(##""lightColor":"#0a00ff""##))

    let states = ##"{"rec": {"light": "dash", "lightColor": 5, "burstColor": "#fff"}, "err": {"burst": "px", "burstColor": "#zzzzzz", "lightColor": "#7c5cff"}}"##
    var expected = Settings()
    expected.effects[.rec].light = .work(.dash)
    expected.effects[.err] = .init(burst: .effect(.px), lightColor: RGBA(hex: 0x7c5cff))
    #expect(try decode("{\"fx_states\": \(states)}") == expected)
}

/// The colour of the light and that of the flash know nothing of each other, and need no effect of their own.
@Test func aChosenColourTakesThePlaceOfThatOfTheState() {
    var settings = Settings(), flag = StateContent()
    flag.lightColors = [Palette.red, Palette.white]
    settings.effects[.rec].lightColor = Palette.violet
    settings.effects[.flag] = .init(burstColor: Palette.lime, lightColor: Palette.pink)
    settings.effects[.begun].lightColor = Palette.pink
    let recording = settings.shine(of: .rec, content: flag)
    #expect(recording.colors == [Palette.violet] && recording.motion == .breath)
    #expect(settings.burstColors(of: .rec, content: StateContent()) == [Palette.red])
    // The light may be calm, its colour is there all the same.
    #expect(settings.shine(of: .begun, content: StateContent()).colors == [Palette.pink])
    // News have a flash only, and the outline goes along with it.
    #expect(settings.burstColors(of: .flag, content: flag) == [Palette.lime])
    #expect(settings.shine(of: .flag, content: flag).colors == [Palette.lime])
    settings.effects[.flag].burstColor = nil
    #expect(settings.shine(of: .flag, content: flag).colors == [Palette.red, Palette.white])
}

/// Nothing looks different until something is chosen.
@Test func theUsualLightIsThatOfTheState() {
    let settings = Settings()
    for state in StateID.allCases where state.spec.part != .hint {
        let shine = settings.shine(of: state, content: StateContent()), spec = state.spec
        #expect(shine.motion == spec.motion && shine.work == .spark && shine.colors == [spec.color] && !shine.goesOnUnderBursts)
        #expect(settings.burstCount(of: state) == spec.bursts && settings.burst(of: state) == (spec.bursts > 0 ? .rays : nil), "\(state)")
    }
    #expect(StateID.allCases.filter(\.lasts) == [.work, .ask, .err, .soon, .last, .begun, .offer, .rec, .call, .stop, .trans, .sync, .hint, .hear])
}

@Test func aChosenLightGivesWayToACalmOne() {
    var settings = Settings(), loud = StateContent()
    loud.repeatsEffect = true
    settings.effects[.rec].light = .work(.wave)
    settings.effects[.begun] = .init(burst: .effect(.px), light: .work(.dash))
    settings.effects[.ask].light = .work(.still)
    settings.effects[.work].light = .blink
    let recording = settings.shine(of: .rec, content: StateContent())
    #expect(recording.motion == .run && recording.work == .wave && recording.goesOnUnderBursts && recording.colors == [Palette.red])
    #expect(settings.shine(of: .work, content: StateContent()).motion == .blink)
    // The beginning of a meeting: endless only when nothing speaks against it.
    #expect(settings.shine(of: .begun, content: loud).work == .dash)
    #expect(settings.shine(of: .begun, content: StateContent()).motion == .steady)
    settings.keepsLastMinuteLit = false
    #expect(settings.shine(of: .begun, content: loud).motion == .steady)
    // The flag brings its colours along.
    loud.lightColors = [Palette.red, Palette.white]
    #expect(settings.shine(of: .flag, content: loud).colors == [Palette.red, Palette.white])

    var machine = NotchMachine()
    settings.effects[.done].burst = .effect(.px)
    settings.effects[.rec].burst = .off
    #expect(machine.handle(.activity([.rec], byUser: false), settings: settings).isEmpty)
    settings.lightsUpWhenDone = false
    #expect(machine.handle(.activity([.done, .rec], byUser: false), settings: settings).isEmpty)
}

@Test func aMeetingHasTheLightOfTheHints() {
    var settings = Settings(), content = StateContent()
    content.shinesAs = .hint
    let usual = settings.shine(of: .rec, content: content)
    #expect(usual.motion == .run && usual.work == .breath && usual.colors == [Palette.hint] && usual.goesOnUnderBursts)
    settings.effects[.hint] = .init(light: .work(.dash), lightColor: Palette.violet)
    settings.effects[.rec].light = .work(.wave)
    let chosen = settings.shine(of: .rec, content: content)
    #expect(chosen == settings.shine(of: .hear, content: StateContent()) && chosen.work == .dash && chosen.colors == [Palette.violet])
    // Claude at work beside them keeps his own.
    #expect(settings.shine(of: .work, content: StateContent()).colors == [StateID.work.spec.color])
}
