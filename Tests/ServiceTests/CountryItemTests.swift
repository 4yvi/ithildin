import AppKit
import CountryCore
import Foundation
import Testing
@testable import Ithildin
@testable import NotchCore

@MainActor
private final class MadeUpCountry: CountryProviding {
    var onChange: () -> Void = {}
    var isReady = true
    var state = CountryState.unknown { didSet { onChange() } }
    let otherProgram: String? = nil
}

private func known(_ code: String) -> CountryState { .known(code: code, ip: "203.0.113.42", previous: nil, changedAt: nil) }

/// The flag without a menu bar: a real one would show up on the Mac that runs the tests.
@MainActor
private final class Stage {
    let country = MadeUpCountry(), model: IslandModel, item: CountryItem
    let still = Shared(false), seen = Shared(false), opened = Shared(0)

    init(patience: Double = 60) {
        var services = NoServices.make()
        services.country = country
        let still = still, seen = seen, opened = opened, model = IslandModel(services: services)
        self.model = model
        item = CountryItem(
            model: model, patience: patience, isStill: { still.value }, isSeen: { _ in seen.value }, makeItem: { nil },
            onSettings: { opened.edit { $0 += 1 } }
        )
        model.onChange = { [weak item] in item?.update() }
        model.servicesChanged()
    }

    var menu: NSMenu {
        let menu = NSMenu()
        item.menuNeedsUpdate(menu)
        return menu
    }
}

@Test func onlyAnotherKnownFlagIsWorthTheEffect() {
    var sign = CountrySign()
    #expect(sign.update(.unknown, canPlay: true) == nil && sign.face == .blank && !sign.isWaiting)
    #expect(sign.update(known("DE"), canPlay: true) == nil && sign.face == .flag("DE"))
    #expect(sign.update(known("DE"), canPlay: true) == nil)
    #expect(sign.update(known("NL"), canPlay: true) == .init(old: "DE", new: "NL"))
    // The network is lost for a moment, the flag still stands.
    #expect(sign.update(.offline, canPlay: true) == nil && sign.face == .flag("NL") && sign.isWaiting)
    #expect(sign.update(known("FR"), canPlay: true) == .init(old: "NL", new: "FR"))
    // And for so long that it has become grey: the same country is no news, another one is.
    for (code, change) in [("FR", nil), ("NL", CountrySign.Change(old: nil, new: "NL"))] {
        #expect(sign.update(.offline, canPlay: true) == nil)
        sign.giveUp()
        #expect(sign.face == .blank && !sign.isWaiting)
        #expect(sign.update(known(code), canPlay: true) == change && sign.face == .flag(code))
    }
    // Out of sight, or nothing may move.
    #expect(sign.update(known("DE"), canPlay: false) == nil && sign.face == .flag("DE"))
    // Without a picture there is nothing to fly apart.
    #expect(sign.update(known("XX"), canPlay: true) == nil && sign.face == .letters("XX"))
    #expect(sign.update(known("NL"), canPlay: true) == nil && sign.face == .flag("NL"))
}

@MainActor
@Test func theFlagInTheMenuBarIsMadeAnewOnlyWhenItChanges() throws {
    let stage = Stage(), view = stage.item.view
    #expect(stage.item.isNeeded && view.look == nil && stage.item.label == "Checking the country")
    stage.country.state = known("NL")
    let flag = try #require(view.flag)
    #expect(view.look == .init(code: "NL", isStill: false) && stage.item.label == "Netherlands")
    stage.model.servicesChanged()
    // Another address and another language are the same flag.
    stage.country.state = .known(code: "NL", ip: "203.0.113.43", previous: nil, changedAt: nil)
    stage.model.settings.language = .ru
    #expect(view.flag === flag && stage.item.label == "Нидерланды")
    stage.still.value = true
    stage.item.update()
    #expect(view.look == .init(code: "NL", isStill: true) && view.flag !== flag)
    stage.model.settings.showsFlagInMenuBar = false
    #expect(!stage.item.isNeeded && view.look == nil && view.flag == nil)
    stage.model.settings.showsFlagInMenuBar = true
    #expect(view.look?.code == "NL")
    stage.model.settings.enabledParts.remove(.flag)
    #expect(!stage.item.isNeeded && view.look == nil)
    stage.model.settings.enabledParts.insert(.flag)
    stage.country.isReady = false
    stage.model.servicesChanged()
    #expect(!stage.item.isNeeded && view.look == nil)
}

@MainActor
@Test func theEffectGoesOnFromTheFlagOnItsWay() async throws {
    let stage = Stage(), item = stage.item
    stage.seen.value = true
    stage.country.state = known("DE")
    #expect(item.change == nil)
    stage.country.state = known("NL")
    #expect(item.change == .init(old: "DE", new: "NL") && item.view.look?.code == "DE")
    // Nothing new, so nothing begins again.
    stage.model.servicesChanged()
    #expect(item.change == .init(old: "DE", new: "NL"))
    stage.country.state = known("FR")
    #expect(item.change == .init(old: "NL", new: "FR") && item.view.look?.code == "NL")
    stage.model.settings.showsFlagInMenuBar = false
    #expect(item.change == nil && item.view.look == nil && item.view.flag == nil)
    // A film that was still being painted does not bring it back.
    try await Task.sleep(for: .milliseconds(300))
    #expect(item.view.look == nil)
    stage.model.settings.showsFlagInMenuBar = true
    stage.country.state = known("DE")
    #expect(item.change == .init(old: "FR", new: "DE"))
    // There is no button to show it over, so it ends with the new flag.
    try await until { item.change == nil }
    #expect(item.view.look?.code == "DE")
}

@MainActor
@Test func aLostCountryKeepsItsFlagForAMoment() async throws {
    let stage = Stage(patience: 0.05), item = stage.item
    stage.country.state = known("NL")
    stage.country.state = .offline
    #expect(item.view.look?.code == "NL" && item.sign.isWaiting)
    try await until { item.sign.face == .blank }
    #expect(item.view.look == nil && item.label == "No connection")
    // Back in time: the flag stays for good.
    stage.country.state = known("NL")
    stage.country.state = .unknown
    stage.country.state = known("NL")
    try await Task.sleep(for: .milliseconds(150))
    #expect(item.view.look?.code == "NL")
}

@MainActor
@Test func theMenuOfTheFlag() {
    let stage = Stage()
    #expect(stage.menu.items.map(\.title) == ["Checking the country", "", "Settings\t⌃⌥,"])
    stage.country.state = .offline
    #expect(stage.menu.items.map(\.title) == ["No connection", "", "Settings\t⌃⌥,"])
    stage.country.state = known("NL")
    let menu = stage.menu
    #expect(menu.items.map(\.title) == ["Netherlands", "203.0.113.42", "", "Settings\t⌃⌥,"] && menu.items[2].isSeparatorItem)
    menu.performActionForItem(at: 3)
    #expect(stage.opened.value == 1)
}
