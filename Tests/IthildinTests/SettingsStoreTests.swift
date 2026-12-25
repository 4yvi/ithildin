import AppKit
import Foundation
import IthildinKit
import LightCore
import Testing
@testable import Ithildin
@testable import NotchCore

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

@Test func readsArgumentsOfTheSettings() throws {
    let options = try LaunchOptions(arguments: ["--demo", "--settings", "fx", "--tab", "work", "--lang", "ru", "--zoom", "1.4"])
    #expect(options.section == .effects && options.effectTab == .work && options.settings.zoom == 1.4)
    #expect(SettingsSection.allCases.map(\.rawValue) == ["gen", "notch", "fx", "cal", "meet", "mirror", "flag", "claude"])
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
