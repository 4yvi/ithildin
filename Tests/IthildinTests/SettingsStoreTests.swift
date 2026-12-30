import AppKit
import Foundation
import IthildinKit
import LightCore
import Testing
@testable import Ithildin
@testable import NotchCore
import PixelCore

private func home(_ url: URL) -> HomeFolder {
    HomeFolder(environment: ["ITHILDIN_HOME": url.path], applicationSupport: URL(fileURLWithPath: "/nowhere"))
}

/// Closed and opened again with another folder for a home: everything is as it was left.
@MainActor
@Test func settingsSurviveARestart() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ithildin-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    #expect(SettingsStore(home: home(folder)).load() == nil)

    let store = SettingsStore(home: home(folder)), island = IslandModel(services: NoServices.make())
    island.onSettings = { store.save($0) }
    let model = SettingsModel(island: island)
    model.setLanguage(.ru)
    model.select(CalendarStyle.city)
    model.changeLight { $0.glow = 120 }
    model.set(.flag, isOn: false)

    let again = try #require(SettingsStore(home: home(folder)).load())
    #expect(again == model.settings && again.language == .ru && again.glow == 120 && !again.enabledParts.contains(.flag))
    #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("settings.v1.json").path))
    let options = try LaunchOptions(arguments: [], settings: again)
    #expect(options.settings == again)
}

@Test func withoutAHomeSettingsLiveInTheDefaults() throws {
    let name = "ithildin-tests-\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let store = SettingsStore(home: HomeFolder(environment: [:], applicationSupport: URL(fileURLWithPath: "/nowhere")), defaults: defaults)
    #expect(store.load() == nil)
    var settings = Settings()
    settings.zoom = 1.4
    store.save(settings)
    #expect(store.load() == settings)
    defaults.set(Data("nonsense".utf8), forKey: SettingsStore.key)
    #expect(store.load() == nil)
}

/// Settings of a later version, or a file somebody has broken by hand.
@Test func nothingInTheFileIsLost() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ithildin-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = SettingsStore(home: home(folder)), file = folder.appendingPathComponent("settings.v1.json")
    func names() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() }

    try Data(#"{"glow": 90, "later": {"x": [1, 2]}}"#.utf8).write(to: file)
    var settings = try #require(store.load())
    #expect(settings.glow == 90)
    settings.glow = 100
    store.save(settings)
    let kept = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
    #expect(kept["glow"] as? Double == 100 && (kept["later"] as? [String: [Int]]) == ["x": [1, 2]])
    #expect(try names() == ["settings.v1.json"])

    let broken = Data(#"{"glow": 90,"#.utf8)
    try broken.write(to: file)
    #expect(store.load() == nil)
    store.save(settings)
    store.save(settings)
    #expect(store.load() == settings)
    let copy = try #require(try names().last)
    #expect(try names().count == 2 && Data(contentsOf: folder.appendingPathComponent(copy)) == broken)
}

/// A trial takes the place of the real services on the notch and leaves with the first real news.
@MainActor
@Test func aTrialGivesWayToRealNews() {
    var scene = DemoWorld.Scene()
    scene.states = [.idle]
    let world = DemoWorld(scene), model = IslandModel(services: world.services)
    model.servicesChanged()
    var shown: [StateID] = []
    model.onStates = { states, _ in shown = states }
    scene.states = [.ask]
    let guest = DemoWorld(scene)
    model.invite(guest.services)
    #expect(shown == [.ask])
    // The buttons belong to the trial.
    model.perform(.allow("0"))
    #expect(shown == [.work] && world.active == [.idle])
    world.set([.rec])
    model.servicesChanged()
    #expect(shown == [.rec] && model.guest == nil)
    guest.set([.done])
    model.servicesChanged()
    #expect(shown == [.rec])
}

/// The clock of the real day does not stop while the owner tries something.
@MainActor
@Test func theRealDayGoesOnBehindATrial() {
    var scene = DemoWorld.Scene()
    // The last minute is over at once.
    (scene.states, scene.minute) = ([.last], 750)
    let world = DemoWorld(scene), model = IslandModel(services: world.services)
    model.servicesChanged()
    var shown: [StateID] = []
    model.onStates = { states, _ in shown = states }
    model.invite(DemoWorld(DemoWorld.Scene()).services)
    #expect(shown == [.idle] && model.guest != nil)
    model.secondPassed()
    #expect(world.active == [.begun] && shown == [.begun] && model.guest == nil)
}

@Test func readsArgumentsOfTheSettings() throws {
    let options = try LaunchOptions(arguments: ["--demo", "--settings", "fx", "--tab", "rec", "--lang", "ru", "--zoom", "1.4"])
    #expect(options.section == .effects && options.effectTab == .state(.rec) && options.settings.zoom == 1.4)
    #expect(SettingsSection.allCases.map(\.rawValue) == ["gen", "notch", "fx", "sounds", "cal", "meet", "hint", "mirror", "flag", "claude", "keys"])
    for arguments in [["--settings", "moon"], ["--settings"], ["--tab", "moon"], ["--zoom", "3"]] {
        #expect(throws: LaunchOptions.Problem.self) { try LaunchOptions(arguments: arguments) }
    }
}

/// VoiceOver reads the strip and opens it.
@MainActor
@Test func theStripSpeaks() {
    let bar = BarView(barHeight: 32, scale: 2)
    bar.describe([], isOpen: false, lang: .en)
    #expect(bar.isAccessibilityElement() && bar.accessibilityRole() == .button)
    #expect(bar.accessibilityLabel() == Phrase.notchAtRest(.en))
    var content = StateContent()
    content.title = "Идёт запись"
    bar.describe([content], isOpen: true, lang: .ru)
    #expect(bar.accessibilityLabel() == "Идёт запись" && bar.accessibilityHelp() == Phrase.closeNotch(.ru))
    var isPressed = false
    bar.onPress = { isPressed = true }
    #expect(bar.accessibilityPerformPress() && isPressed)
}

/// Every picture of the settings moves, and stands still for those who want less motion.
@MainActor
@Test func previewsAreNotEmpty() {
    for (index, effect) in BurstEffect.allCases.enumerated() {
        let frames = stride(from: 0.0, to: 4000, by: 100).map {
            PreviewLight.burst(effect, width: 160, index: index, colors: PreviewLight.colors(at: index), seed: EffectPreview.seed, nowMs: $0)
        }
        #expect(frames.contains { $0 != frames[0] }, "\(effect)")
    }
    let still = [0.0, 900].map {
        PreviewLight.burst(.rays, width: 160, index: 0, colors: PreviewLight.colors(at: 0), seed: EffectPreview.seed, nowMs: $0, isStill: true)
    }
    #expect(still[0] == still[1])
}

/// The code of a country is written in pixels, any other text and any other value as before.
@MainActor
@Test func onlyTheCountryIsWrittenInPixels() throws {
    func width(_ text: String, _ state: StateID) -> Double {
        let bar = BarView(barHeight: 32, scale: 2)
        bar.show(Ordering.bar([state]) { _ in StateContent(text: text) })
        return bar.rightWidth
    }
    let pixels = try #require(Letters.width("NL"))
    #expect(width("NL", .flag) == (pixels + 22).rounded() && width("NL", .flag) != width("NL", .soon))
    #expect(width("N1", .flag) == width("N1", .soon))
}
