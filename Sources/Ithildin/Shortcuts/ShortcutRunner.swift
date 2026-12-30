import AppKit
import NotchCore

/// Does what a shortcut is for. What is switched off or has nothing to do now stays as it is: nothing else is done instead.
@MainActor
final class ShortcutRunner {
    private let model: IslandModel, panel: PanelHost, controller: NotchController
    /// Takes away what is being tried in the settings: a shortcut means the real things.
    var endTrial: () -> Void = {}
    var quit: () -> Void = { NSApp.terminate(nil) }

    init(model: IslandModel, panel: PanelHost, controller: NotchController) {
        (self.model, self.panel, self.controller) = (model, panel, controller)
    }

    private var hints: any HintProviding { model.services.hints }

    func run(_ action: ShortcutAction) {
        if let part = action.part, !model.settings.enabledParts.contains(part) { return }
        switch action {
        case .allow, .deny: answer(action)
        case .panel: controller.togglePanel()
        case .settings: controller.openSettings()
        case .quit: quit()
        case .sounds: model.settings.sounds.isOn.toggle()
        case .dayBack: showDay { $0 - 1 }
        case .dayForward: showDay { $0 + 1 }
        case .today: showDay { _ in 0 }
        case .sync: sync()
        case .hints, .microphone, .ask, .mode, .clear, .pin: if hints.isReady { runHints(action) }
        case .turnClaude, .turnCalendar, .turnRecorder, .turnSync, .turnCountry, .turnHints:
            if let part = action.turns { model.settings.enabledParts.formSymmetricDifference([part]) }
        default:
            // Of the real things, whatever is being tried.
            guard let target = ContentBuilder(services: model.services, settings: model.settings).target(of: action) else { return }
            endTrial()
            model.perform(target)
        }
    }

    private func runHints(_ action: ShortcutAction) {
        let isPossible = switch action {
        case .microphone, .mode: hints.hints.isOn
        // Without the notch there is no field.
        case .ask: controller.hasNotch
        case .clear: hints.cards.contains { !$0.isPinned }
        case .pin: !hints.cards.isEmpty
        default: true
        }
        if !isPossible { return }
        endTrial()
        switch action {
        case .hints: model.perform(.toggle)
        case .microphone: model.perform(.microphone)
        case .ask:
            if !hints.hints.isOn { model.perform(.toggle) }
            controller.openPanel()
            panel.beginTyping()
        case .mode: model.perform(.mode(model.settings.hints.mode == .work ? .interview : .work))
        case .clear: for card in hints.cards where !card.isPinned { hints.close(card.id) }
        case .pin: if let card = hints.cards.last { hints.pin(card.id, !card.isPinned) }
        default: break
        }
    }

    /// The request has to be on the screen with its buttons, not only somewhere in the notch. Never "always".
    private func answer(_ action: ShortcutAction) {
        guard controller.isSeenOpen, panel.showsRequest, let target = model.builder.target(of: action) else { return }
        model.performByShortcut(target)
    }

    private func showDay(_ step: (Int) -> Int) {
        guard controller.hasNotch else { return }
        controller.openPanel()
        panel.moveDay(step)
    }

    /// As the button of the settings.
    private func sync() {
        let sync = model.services.sync
        guard sync.isReady, sync.syncTakeover == nil else { return }
        endTrial()
        sync.syncNow(dryRun: false)
    }
}
