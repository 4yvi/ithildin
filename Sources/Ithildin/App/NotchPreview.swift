import CalendarCore
import IthildinKit
import LightCore
import NotchCore

/// Shows on the notch what the owner is choosing in the settings. The things it shows are made up, the real ones come
/// back as soon as anything happens to them, or when the settings are closed.
@MainActor
final class NotchPreview {
    enum Trial: Equatable {
        /// The answer to the pointer.
        case hint
        case flash(BurstEffect, [RGBA])
        /// The light of a state for as long as it lasts.
        case light(StateID)
        /// The open panel with the chosen calendar.
        case calendar
        case country(String)
        case ask, askWhileRecording, done
    }

    private let model: IslandModel, panel: PanelHost, controller: NotchController
    private var world: DemoWorld?
    /// Takes the light of a state away again. Nil when there is none.
    private var lightEnd: Task<Void, Never>?
    var lightSeconds = 6.0
    /// Nothing made up may cover these.
    private static let important: Set<StateID> = [.rec, .offer, .stop, .ask, .last, .begun, .hear]
    private var isBusy: Bool {
        !Self.important.isDisjoint(with: Ordering.visible(model.services.states.active, model.settings))
    }

    init(model: IslandModel, panel: PanelHost, controller: NotchController) {
        self.model = model
        self.panel = panel
        self.controller = controller
    }

    func show(_ trial: Trial) {
        lightEnd?.cancel()
        lightEnd = nil
        switch trial {
        case .hint: controller.showHint()
        case .flash(let effect, let colors): if isBusy { end() } else { controller.flash(effect, colors: colors) }
        case .light(let state): light(state)
        case .calendar:
            invite([.soon], isQuiet: true)
            panel.look(at: "1")
            controller.send(.present(.full))
        case .country(let code): invite([.flag], country: code)
        case .ask: invite([.ask])
        case .askWhileRecording: invite([.ask, .rec])
        case .done: invite([.done])
        }
    }

    /// The picture on the page is enough when there is something real to see, or when the state never gets to the notch.
    private func light(_ state: StateID) {
        if isBusy || !model.settings.shows(state) { return end() }
        // What is on already changes with the settings by itself.
        if controller.main != state || controller.presentation.mode != .shut {
            invite([state], isQuiet: true)
            // Some open their card, and the light is seen best around the closed notch.
            controller.send(.present(.shut))
        }
        if model.guest == nil { return }
        lightEnd = Task { [weak self, lightSeconds] in
            try? await Task.sleep(for: .seconds(lightSeconds))
            if !Task.isCancelled { self?.endLight() }
        }
    }

    /// Nobody looks at the settings any more. The other trials have buttons of their own to be pressed.
    func endLight() { if lightEnd != nil { end() } }

    func end() {
        lightEnd?.cancel()
        lightEnd = nil
        // Without a trial there may be a real flash, and it is not ours to end.
        if model.guest == nil && !controller.isTrying {
            world = nil
            return
        }
        controller.endFlash()
        model.invite(nil)
        world = nil
    }

    func languageChanged(_ lang: Lang) { world?.isRussian = lang == .ru }

    private func invite(_ states: [StateID], country: String = "NL", isQuiet: Bool = false) {
        var scene = DemoWorld.Scene()
        scene.states = states
        scene.minute = DemoMix.minute(for: states)
        scene.country = country
        let world = DemoWorld(scene)
        world.hintSettings = model.settings.hints
        world.isRussian = model.settings.language == .ru
        self.world = world
        // The same thing twice in a row is news both times.
        controller.show([.idle], byUser: true)
        model.invite(world.services)
        if isQuiet { controller.endFlash() }
    }
}
