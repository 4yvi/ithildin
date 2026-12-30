import AppKit
import IthildinKit
import NotchCore
import PixelCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let options: LaunchOptions
    /// Kept for as long as the app runs. Nil when nothing real is behind it.
    var instance: SingleInstance?
    private var controller: NotchController?
    private var model: IslandModel?
    private var settings: SettingsWindowController?
    private var reader: ReaderWindowController?
    private var live: LiveServices?
    /// Nil for the demo, the pictures and the measurements: they stay out of the Dock.
    private var dock: DockPresence?
    private var stack: HintStackController?
    /// Nil for the demo, the pictures and the measurements: their shortcuts would be taken from the real app.
    private var hotKeys: HotKeyCenter?
    private var recordingItem: RecordingItem?
    /// Nil for the demo, the pictures and the measurements: their country is made up. Nor beside the real app.
    private var countryItem: CountryItem?

    init(options: LaunchOptions) { self.options = options }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let world = DemoWorld(options.scene)
        world.hintSettings = options.settings.hints
        world.isRussian = options.settings.language == .ru
        let home = SettingsStore.home
        // The demo, the pictures and the measurements touch nothing real.
        let isLive = options.isLive
        let migrated = isLive ? ServiceMemory(home: home).migrated(options.settings) : nil
        let start = migrated ?? options.settings
        // Only the app itself is heard: neither the demo nor the measurements.
        let player: any SoundPlaying = options.command == .run ? SoundPlayer() : NoSound()
        let live = isLive ? LiveServices(home: home, settings: start, player: player) : nil
        let services = live?.services ?? (options.hasNoServices ? NoServices.make() : world.services)
        let model = IslandModel(services: services, settings: start)
        let panel = PanelHost(model: model, dayOffset: options.dayOffset(model), selected: options.selectedEvent(model))
        let controller = NotchController(panel: panel, settings: model.settings)
        let preview = NotchPreview(model: model, panel: panel, controller: controller)
        let dock = options.command == .run ? DockPresence() : nil
        self.dock = dock
        let settings = SettingsWindowController(model: SettingsModel(island: model, preview: preview, player: player), dock: dock)
        // Only the real window keeps its place between the starts.
        let reader = ReaderWindowController(
            model: ReaderModel(island: model), defaults: options.command == .run && !home.isOverridden ? .standard : nil, dock: dock
        )
        live?.sounds.onRecording = { [weak settings] in settings?.model.board.stop() }
        settings.model.hasNotch = { NSScreen.screens.contains { NotchMetrics($0) != nil } }
        settings.model.tab = options.effectTab
        settings.model.search = options.search
        (self.model, self.controller, self.settings, self.reader, self.live) = (model, controller, settings, reader, live)
        Self.connect(model, panel, controller)
        model.onRead = { [weak reader] in reader?.show($0, of: $1, by: $2) }
        controller.onSettings = { [weak settings] in settings?.show() }

        let store = options.keepsSettings(home: home) ? SettingsStore(home: home) : nil
        if let migrated { store?.save(migrated) }
        let stack = HintStackController(model: model) { [weak controller] in controller?.tracker.metrics ?? .menuBar }
        self.stack = stack
        model.onSettings = { [weak self, weak controller, weak settings, weak world, weak preview, weak live, weak stack] new in
            store?.save(new)
            live?.settings = new
            if world?.isRussian != (new.language == .ru) { world?.isRussian = new.language == .ru }
            world?.hintSettings = new.hints
            preview?.languageChanged(new.language)
            controller?.settings = new
            self?.hotKeys?.set(new.shortcuts.active)
            stack?.update()
            settings?.languageChanged(new.language)
        }
        if let live { Self.connect(live, model, controller) }
        // Two copies would both answer to the same keys, so one with a folder of its own has them only when it is told to.
        if options.command == .run, live != nil, !home.isOverridden || ProcessInfo.processInfo.environment["ITHILDIN_KEYS"] == "1" {
            let runner = ShortcutRunner(model: model, panel: panel, controller: controller)
            runner.endTrial = { [weak preview] in preview?.end() }
            hotKeys = Self.makeHotKeys(runner, settings.model, model.settings)
        }
        let item = RecordingItem(model: model) { [weak controller] in controller?.openSettings() }
        recordingItem = item
        let showItem = { [weak item, weak controller] in item?.update(hasNotch: controller?.hasNotch == true) ?? () }
        controller.onScreen = { [weak stack] in
            showItem()
            stack?.update()
        }
        let countryItem = options.command != .run || home.isOverridden ? nil : CountryItem(model: model) { [weak controller, weak settings] in
            controller?.send(.present(.shut))
            settings?.show(.country)
        }
        self.countryItem = countryItem
        model.onChange = { [weak settings, weak reader, weak live, weak countryItem, weak stack] in
            live?.lookForSounds()
            settings?.model.refresh()
            reader?.refresh()
            showItem()
            countryItem?.update()
            stack?.update()
        }
        MainMenu.install(model.settings.language, settings: settings)

        switch options.command {
        case .bench(let subject):
            Task {
                let isGood = await BenchCommand.run(controller, world: world, settings: settings, subject: subject)
                exit(isGood ? 0 : 1)
            }
        case .benchLive:
            model.servicesChanged()
            live?.start()
            Task { exit(await BenchCommand.rest(controller) ? 0 : 1) }
        case .demo:
            model.servicesChanged()
            if let mode = options.mode { controller.send(.present(mode)) }
            if let section = options.section { settings.show(section) }
            if let text = options.reader, let id = options.recordingID(model) { reader.show(text, of: id) }
        case .run:
            model.servicesChanged()
            live?.start()
            let memory = ServiceMemory(home: home), isFirst = live != nil && memory.isFirstStart()
            live?.login?.switchOnAtFirstStart(isWanted: start.launchesAtLogin)
            // The flag in the menu bar says little about the app, so the first time the window tells that the app runs and what can be switched on.
            if let section = options.section ?? (isFirst ? .general : nil) { settings.show(section) }
            instance?.watch { [weak settings] in settings?.show() }
        case .snapshot:
            break
        }
    }

    /// Hooks that wait get no answer, the questions stay in the terminal.
    func applicationWillTerminate(_ notification: Notification) {
        reader?.remember()
        instance?.leave()
        live?.stop()
        hotKeys?.stop()
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        settings?.model.refresh()
        stack?.update()
    }

    /// A click on the icon in the Dock brings the last window back, also one that was put away there. Without a window the
    /// app was opened again from the Finder: there is nothing else to show.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if dock?.bringLastForward() != true { settings?.show() }
        return false
    }

    private static func makeHotKeys(_ runner: ShortcutRunner, _ settings: SettingsModel, _ start: Settings) -> HotKeyCenter {
        let center = HotKeyCenter()
        center.onPress = { runner.run($0) }
        settings.keys = ShortcutKeys(
            isFree: { [weak center] in center?.isFree($0) ?? true }, ofSystem: SystemShortcuts.enabled, refused: { [weak center] in center?.refused ?? [] },
            pause: { [weak center] in center?.isPaused = $0 }, tryAgain: { [weak center] in center?.tryAgain() }
        )
        center.listen()
        center.set(start.shortcuts.active)
        return center
    }

    /// Whether anything can be seen decides whether Claude waits for an answer from here.
    static func connect(_ live: LiveServices, _ model: IslandModel, _ controller: NotchController) {
        live.claude.canShow = { [weak model, weak controller] in
            controller?.isSeen == true && model?.settings.enabledParts.contains(.claude) == true
        }
        live.claude.isWanted = { [weak model] in model?.settings.enabledParts.contains(.claude) == true }
        live.recorder.adopt = { [weak model] in model?.settings = $0 }
        let onSettings = model.onSettings
        model.onSettings = { [weak live] in
            onSettings($0)
            // Claude may have been switched off: nobody waits for an answer that cannot be given.
            live?.claude.visibilityChanged()
        }
        controller.onPresentation = { [weak live] presentation in
            live?.states.presentationChanged(presentation)
            live?.claude.presentationChanged(presentation.mode)
            // The notch is being drawn right now, so its states change a moment later.
            DispatchQueue.main.async { live?.claude.visibilityChanged() }
        }
    }

    /// States and words go down to the notch, clicks go back up.
    static func connect(_ model: IslandModel, _ panel: PanelHost, _ controller: NotchController) {
        model.onStates = { [weak controller] in controller?.show($0, byUser: $1) }
        model.onRepeated = { [weak controller] in controller?.repeated($0) }
        model.onLeave = { [weak controller] in controller?.send(.dismiss) }
        model.onContent = { [weak controller] in controller?.contentChanged() }
        controller.content = { [weak model] in model?.builder.content(of: $0) ?? StateContent() }
        controller.voices = { [weak model] in model?.voices ?? Voices() }
        controller.hearsRoom = { [weak model] in model?.hearsRoom == true }
        controller.onSecond = { [weak model] in model?.secondPassed() }
        controller.onPress = { [weak model, tips = panel.tips] in
            if let ago = $0 {
                model?.pressBegan(ago: ago)
                tips.close()
            } else {
                model?.pressEnded()
            }
        }
        controller.onWake = { [weak model] in model?.buttonsMoved() }
        controller.onTimeout = { [weak model] in model?.timedOut($0) }
        panel.draft.onTyping = { [weak controller] in controller?.send(.typing($0)) }
        panel.onInteraction = { [weak controller] in controller?.panelInteraction() }
        panel.actions.dismiss = { [weak controller] in controller?.send(.dismiss) }
        panel.actions.openSettings = { [weak controller] in controller?.openSettings() }
    }
}
