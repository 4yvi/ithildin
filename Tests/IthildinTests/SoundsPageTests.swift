import AppKit
import NotchCore
import SoundCore
import Testing
@testable import Ithildin

/// Writes down what would be heard.
private final class Listener: SoundPlaying, @unchecked Sendable {
    var played: [SoundPick] = []
    func play(_ pick: SoundPick, level: Double, limit: Double?, done: @escaping @Sendable () -> Void) {
        played.append(pick)
        done()
    }
    func stop() {}
}

/// The buttons are heard also with all the sounds switched off, and touch nothing but the sounds.
@MainActor
@Test func whatIsChosenIsHeard() {
    let listener = Listener(), island = IslandModel(services: DemoWorld(DemoWorld.Scene()).services, settings: DemoWorld.settings)
    let model = SettingsModel(island: island, player: listener)
    model.setSounds(isOn: false)
    #expect(listener.played.isEmpty && !island.settings.sounds.isOn)
    model.select(.bowl as SoundTheme)
    model.select(.door as SoundID, for: .soon)
    model.select(.pixel as SoundTheme?, for: .soon)
    model.listen(to: .finale as SoundID)
    #expect(listener.played == [SoundPick(.ask, .bowl), SoundPick(.door, .bowl), SoundPick(.door, .pixel), SoundPick(.finale, .bowl)])
    model.playAllSounds()
    #expect(model.board.isRunning)
    model.open(.sounds)
    #expect(!model.board.isRunning)
    model.shuffleSounds()
    #expect(island.settings.sounds.theme == .bowl && !island.settings.sounds.isOn && island.settings.sounds[.soon].theme == .pixel)
    model.restoreSounds()
    #expect(island.settings == DemoWorld.settings && !model.board.isRunning)
}
