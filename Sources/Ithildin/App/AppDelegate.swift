import AppKit
import NotchCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let options: LaunchOptions
    private var controller: NotchController?
    private var model: IslandModel?
    private var settings: SettingsWindowController?

    init(options: LaunchOptions) { self.options = options }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let world = DemoWorld(options.scene)
        world.isRussian = options.settings.language == .ru
        // Until the real services come the app has nothing of its own to tell.
        let isMadeUp = options.command != .run && !options.hasNoServices
        let model = IslandModel(services: isMadeUp ? world.services : NoServices.make(), settings: options.settings)
        let panel = PanelHost(model: model, dayOffset: options.dayOffset(model), selected: options.selectedEvent(model))
        let controller = NotchController(panel: panel, settings: model.settings)
        let preview = NotchPreview(model: model, panel: panel, controller: controller)
        let settings = SettingsWindowController(model: SettingsModel(island: model, preview: preview))
        settings.model.tab = options.effectTab
        settings.model.search = options.search
        (self.model, self.controller, self.settings) = (model, controller, settings)
        Self.connect(model, panel, controller)
        controller.onSettings = { [weak settings] in settings?.show() }

        let home = SettingsStore.home, store = options.keepsSettings(home: home) ? SettingsStore(home: home) : nil
        model.onSettings = { [weak controller, weak settings, weak world, weak preview] new in
            store?.save(new)
            world?.isRussian = new.language == .ru
            preview?.languageChanged(new.language)
            controller?.settings = new
            settings?.languageChanged(new.language)
        }
        model.onChange = { [weak settings] in settings?.model.refresh() }
        NSApp.mainMenu = MainMenu.make(model.settings.language, settings: settings)

        switch options.command {
        case .bench(let isAboutWork):
            Task {
                let isGood = await BenchCommand.run(controller, world: world, settings: settings, isAboutWork: isAboutWork)
                exit(isGood ? 0 : 1)
            }
        case .demo:
            model.servicesChanged()
            if let mode = options.mode { controller.send(.present(mode)) }
            if let section = options.section { settings.show(section) }
        case .run:
            model.servicesChanged()
            if let section = options.section { settings.show(section) }
        case .snapshot:
            break
        }
    }

    /// Opened again from the Finder: there is nothing else to show.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settings?.show()
        return false
    }

    /// States and words go down to the notch, clicks go back up.
    private static func connect(_ model: IslandModel, _ panel: PanelHost, _ controller: NotchController) {
        model.onStates = { [weak controller] in controller?.show($0, byUser: $1) }
        model.onRepeated = { [weak controller] in controller?.repeated($0) }
        model.onContent = { [weak controller] in controller?.contentChanged() }
        controller.content = { [weak model] in model?.builder.content(of: $0) ?? StateContent() }
        controller.onSecond = { [weak model] in model?.shown.states.secondPassed() }
        controller.onTimeout = { [weak model] in model?.timedOut($0) }
        panel.onInteraction = { [weak controller] in controller?.panelInteraction() }
        panel.actions.dismiss = { [weak controller] in controller?.send(.dismiss) }
        panel.actions.openSettings = { [weak controller] in controller?.openSettings() }
    }
}
