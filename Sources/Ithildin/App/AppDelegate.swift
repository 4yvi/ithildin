import AppKit
import NotchCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let options: LaunchOptions
    private var controller: NotchController?
    private var model: IslandModel?

    init(options: LaunchOptions) { self.options = options }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Until the real services come the app has nothing of its own to tell.
        let world = DemoWorld(options.scene)
        world.isRussian = options.settings.language == .ru
        let model = IslandModel(services: world.services, settings: options.settings)
        let panel = PanelHost(model: model, dayOffset: options.dayOffset(model), selected: options.selectedEvent(model))
        let controller = NotchController(panel: panel, settings: model.settings)
        (self.model, self.controller) = (model, controller)
        Self.connect(model, panel, controller)
        controller.onSettings = { [weak self] in self?.openSettings() }

        switch options.command {
        case .bench(let isAboutWork):
            Task {
                let isGood = await BenchCommand.run(controller, world: world, isAboutWork: isAboutWork)
                exit(isGood ? 0 : 1)
            }
        case .demo:
            model.servicesChanged()
            if let mode = options.mode { controller.send(.present(mode)) }
        case .run, .snapshot:
            break
        }
    }

    /// States and words go down to the notch, clicks go back up.
    private static func connect(_ model: IslandModel, _ panel: PanelHost, _ controller: NotchController) {
        model.onStates = { [weak controller] in controller?.show($0, byUser: $1) }
        model.onContent = { [weak controller] in controller?.contentChanged() }
        model.onSettings = { [weak controller] in controller?.settings = $0 }
        controller.content = { [weak model] in model?.builder.content(of: $0) ?? StateContent() }
        controller.onSecond = { [weak model] in model?.services.states.secondPassed() }
        controller.onTimeout = { [weak model] in model?.timedOut($0) }
        panel.onInteraction = { [weak controller] in controller?.panelInteraction() }
        panel.actions.dismiss = { [weak controller] in controller?.send(.dismiss) }
        panel.actions.openSettings = { [weak controller] in controller?.openSettings() }
    }

    /// The window of the settings belongs here.
    private func openSettings() {}
}
