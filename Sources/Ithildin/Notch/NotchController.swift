import AppKit
import IthildinKit
import LightCore
import NotchCore
import PixelCore

/// Holds the notch together: the states come in, the windows, the light and the pointer live here.
@MainActor
final class NotchController {
    var settings: Settings {
        didSet {
            if settings == oldValue { return }
            if settings.zoom != oldValue.zoom { buildStage() }
            if settings.language != oldValue.language || settings.shortcuts != oldValue.shortcuts { stage?.islandWindow.island.menu = makeMenu() }
            // Some states may be hidden or shown by it.
            perform(machine.handle(.activity(states, byUser: false), settings: settings))
            refresh()
        }
    }
    private(set) var reduceMotion: Bool
    /// For the tests: whatever this Mac is set to.
    private let forcedStillness: Bool?
    private var light: LightSettings { settings.light(reduceMotion: reduceMotion) }

    /// What the states say. Asked again on every refresh.
    var content: (StateID) -> StateContent = { _ in StateContent() }
    /// Called after every opening and closing.
    var onPresentation: (Presentation) -> Void = { _ in }
    /// Called every second while something counts time, before the notch is drawn again.
    var onSecond: () -> Void = {}
    /// How loud the voices in the recording are. Asked only while it can be seen.
    var voices: () -> Voices = { Voices() }
    /// The hints listen outside a meeting. Only the open panel shows how loud that is.
    var hearsRoom: () -> Bool = { false }
    /// A card has not been answered in time.
    var onTimeout: (StateID) -> Void = { _ in }
    var onSettings: () -> Void = {}
    /// The screen with the notch has come or gone.
    var onScreen: () -> Void = {}
    /// Seconds since a mouse button or a key went down in the notch. Nil: it is up again.
    var onPress: (Double?) -> Void = { _ in }
    /// The light on the notch is there because of the settings. Real news take it over.
    private(set) var isTrying = false
    /// For the measurements: a hand on the mouse must not change them.
    var ignoresPointer = false

    var presentation: Presentation { machine.presentation }
    var visible: [StateID] { machine.visible }
    /// Whether there is a notch the owner can see. Over a full-screen program it hides, if the settings say so.
    var isSeen: Bool { stage != nil && !(settings.hidesInFullScreen && tracker.isFullScreen) }
    var hasNotch: Bool { stage != nil }
    var main: StateID { machine.main }

    let tracker: ScreenTracker
    private let panel: any IslandPanel
    /// As they came, before the settings had their say.
    private var states: [StateID] = [.idle]
    private var machine = NotchMachine()
    private var stage: Stage?
    private var queue = BurstQueue()
    private var pointer = 0.0
    private let hoverSeed = BurstQueue.randomSeed()
    /// The answer to the pointer, the outline of a notch without news, the light of a state, a state in place of the rest.
    private var hover = HoverFade(), outline = HoverFade(), seen = HoverFade(), presence = HoverFade()
    /// The light of the last state. It stays as it was while it goes.
    private var shine = Shine()
    /// What was painted last, for the tests.
    private(set) var scene: LightScene?
    private var timers: [NotchTimer: Task<Void, Never>] = [:]
    private var clockwork: Timer?
    let voiceBeat = VoiceBeat()
    private var settle: Task<Void, Never>?
    private var outsideClicks: Any?
    private var hint: Task<Void, Never>?

    /// Everything that belongs to one screen.
    private struct Stage {
        let metrics: NotchMetrics
        let lightWindow: LightWindow
        let islandWindow: IslandWindow
        let bar: BarView
        let clock: FrameClock
        var animator: IslandAnimator
        var isOpen = false
    }

    init(panel: any IslandPanel, settings: Settings = Settings(), tracker: ScreenTracker = ScreenTracker(), stillness: Bool? = nil) {
        self.panel = panel
        forcedStillness = stillness
        reduceMotion = stillness ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        self.settings = settings
        self.tracker = tracker
        voiceBeat.listen = { [weak self] in self?.voices() ?? Voices() }
        voiceBeat.onPicture = { [weak self] in self?.show($0) }
        tracker.onChange = { [weak self] in self?.screenChanged() }
        tracker.onWake = { [weak self] in self?.onWake() }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.motionChanged() }
        }
        buildStage()
    }

    var clock: FrameClock? { stage?.clock }
    var film: LightFilm? { stage?.lightWindow.light.film }
    var islandWindow: IslandWindow? { stage?.islandWindow }
    var isFlashing: Bool { !queue.isEmpty }
    /// Of every flash there is, for the tests.
    var flashColors: [[RGBA]] { queue.bursts.map(\.colors) }

    // MARK: - States

    /// Takes new states, the newest first. The news light up, and the notch opens when it has to.
    func show(_ states: [StateID], byUser: Bool = false) {
        self.states = states
        perform(machine.handle(.activity(states, byUser: byUser), settings: settings))
        refresh()
    }

    /// Goes straight to a picture, without any light. For the demo and the measurements.
    func set(_ states: [StateID], mode: NotchMode) {
        self.states = states
        _ = machine.handle(.activity(states, byUser: true), settings: settings)
        perform(machine.handle(.present(mode), settings: settings))
        refresh()
    }

    func fire(_ state: StateID, count: Int, effect: BurstEffect? = nil) {
        isTrying = false
        guard !reduceMotion, let effect = effect ?? settings.burst(of: state) else { return }
        queue.fire(count: count, effect: effect, colors: settings.burstColors(of: state, content: content(state)), nowMs: FrameClock.nowMs)
        stage?.clock.isRunning = !tracker.isAsleep
    }

    /// One flash of an effect that is being tried in the settings, instead of all the others.
    func flash(_ effect: BurstEffect, colors: [RGBA]) {
        if presentation.mode != .shut { send(.present(.shut)) }
        queue.removeAll()
        if reduceMotion { return }
        isTrying = true
        queue.fire(count: 1, effect: effect, colors: colors, nowMs: FrameClock.nowMs)
        stage?.clock.isRunning = !tracker.isAsleep
    }

    func endFlash() {
        isTrying = false
        hint?.cancel()
        send(.showHint(false))
        queue.removeAll()
        refresh()
    }

    /// Answers for a moment as if the pointer were on the notch.
    func showHint() {
        isTrying = true
        hint?.cancel()
        send(.showHint(true))
        hint = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.8))
            if !Task.isCancelled { self?.send(.showHint(false)) }
        }
    }

    /// A click inside the panel keeps it open and may change its size.
    func panelInteraction() {
        send(.panelInteraction)
        refresh()
    }

    /// Open until it is closed by hand, as after a click.
    func openPanel() {
        if !hasNotch { return }
        if presentation.mode != .full { send(.present(.full)) }
        panelInteraction()
    }

    func togglePanel() { if presentation.mode == .shut { openPanel() } else { send(.dismiss) } }

    /// The screen is on again: whatever is there has not been seen yet.
    var onWake: () -> Void = {}

    /// Something is open, and the screen is on.
    var isSeenOpen: Bool { hasNotch && presentation.mode != .shut && !tracker.isAsleep }

    /// The same state has news of its own: another session asks while the first one is still waiting.
    func repeated(_ state: StateID) {
        perform(machine.handle(.repeated(state), settings: settings))
        refresh()
    }

    /// The states are the same, their words may be not.
    func contentChanged() { refresh() }

    // MARK: - Input

    func send(_ input: NotchInput) {
        let before = machine.presentation
        perform(machine.handle(input, settings: settings))
        if machine.presentation != before { refresh() }
    }

    private func perform(_ effects: [NotchEffect]) {
        for effect in effects {
            switch effect {
            case .cancel(let timer):
                timers.removeValue(forKey: timer)?.cancel()
            case .schedule(let timer):
                timers[timer]?.cancel()
                timers[timer] = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(timer.delayMs))
                    if !Task.isCancelled { self?.send(timer == .hover ? .hoverDelayElapsed : .leaveDelayElapsed) }
                }
            case .fire(let count, let state):
                fire(state, count: count)
            case .timeout(let state, _):
                onTimeout(state)
            }
        }
    }

    private func pointerChanged(_ change: IslandView.Pointer) {
        if ignoresPointer { return }
        switch change {
        case .entered: send(.pointerEntered)
        case .exited: send(.pointerExited)
        case .moved(let place): pointer = place
        case .clickedBar: send(.barClicked)
        }
    }

    // MARK: - Windows

    private func screenChanged() {
        if tracker.metrics?.zoomed(settings.zoom) != stage?.metrics { buildStage() }
        refresh()
        onScreen()
    }

    private func motionChanged() {
        let now = forcedStillness ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if now == reduceMotion { return }
        reduceMotion = now
        queue.removeAll()
        buildStage()
    }

    /// Nothing may go on listening or ticking without a screen.
    private func takeStageDown() {
        settle?.cancel()
        settle = nil
        voiceBeat.isRunning = false
        watchOutsideClicks(false)
        guard let stage else { return }
        self.stage = nil
        stage.clock.invalidate()
        stage.lightWindow.light.film.stop()
        stage.lightWindow.close()
        stage.islandWindow.onFocusLost = {}
        stage.islandWindow.close()
    }

    private func buildStage() {
        takeStageDown()
        _ = machine.handle(.present(.shut), settings: settings)
        timers.values.forEach { $0.cancel() }
        timers = [:]
        scheduleClockwork()
        guard let metrics = tracker.metrics?.zoomed(settings.zoom) else { return }
        let bar = BarView(barHeight: metrics.barHeight, scale: metrics.pictureScale, reduceMotion: reduceMotion)
        let lightWindow = LightWindow(metrics: metrics)
        let islandWindow = IslandWindow(metrics: metrics, bar: bar, panel: panel)
        islandWindow.island.onPointer = { [weak self] in self?.pointerChanged($0) }
        islandWindow.island.menu = makeMenu()
        bar.onPress = { [weak self] in self?.send(.barClicked) }
        islandWindow.onEscape = { [weak self] in self?.send(.escape) }
        islandWindow.onFocusLost = { [weak self] in self?.send(.focusLost) }
        islandWindow.onPress = { [weak self] in self?.onPress($0) }
        let clock = FrameClock(view: lightWindow.light)
        clock.onTick = { [weak self] in self?.tick(nowMs: $0) }
        let size = SizeRules.island(
            mode: .shut, magnification: 1, sideWidth: 0, cameraWidth: metrics.cameraWidth, barHeight: metrics.barHeight,
            screenWidth: metrics.screenWidth, panelHeight: 0
        )
        // Nothing changes at rest, so nobody else would give the window its first size, and it would never see the pointer.
        islandWindow.fit(size)
        stage = Stage(
            metrics: metrics, lightWindow: lightWindow, islandWindow: islandWindow, bar: bar, clock: clock,
            animator: IslandAnimator(size: size)
        )
        refresh()
        lightWindow.orderFrontRegardless()
        islandWindow.orderFrontRegardless()
    }

    /// Whether it makes room for a program that fills the screen.
    private var isCovered: Bool {
        settings.hidesInFullScreen && tracker.isFullScreen && presentation.mode == .shut && !presentation.isHovering
    }

    /// What stays even there: nobody may be recorded without a sign of it, and nobody wants to miss a beginning.
    private static let alwaysSeen: Set<StateID> = [.rec, .stop, .offer, .last, .begun, .hear]
    /// What the closed notch shows, the main one first.
    var visibleInBar: [StateID] { isCovered ? visible.filter(isAlwaysSeen) : visible }
    /// The news of a recording that has ended by itself too, and a call the hints listen to.
    private func isAlwaysSeen(_ id: StateID) -> Bool {
        if Self.alwaysSeen.contains(id) { return true }
        let content = id == .call ? content(id) : StateContent()
        return content.mark == .bang || content.iconColor != nil
    }
    private var isHidden: Bool { isCovered && visibleInBar.isEmpty }

    /// Takes the states and the mode to the windows. The size moves there by itself.
    private func refresh() {
        scheduleClockwork()
        guard let stage else { return }
        let isHeard = !Set(visibleInBar).isDisjoint(with: [.rec, .hear]) || self.presentation.mode != .shut && hearsRoom()
        voiceBeat.isRunning = isHeard && !tracker.isAsleep && !reduceMotion
        let presentation = presentation, visible = visible, metrics = stage.metrics, isOpen = presentation.mode != .shut
        stage.bar.show(isHidden ? .empty : Ordering.bar(visibleInBar, content: content))
        stage.bar.describe(visible.map(content), isOpen: isOpen, lang: settings.language)

        let side = stage.bar.sideWidth
        let width = SizeRules.openWidth(
            mode: presentation.mode, sideWidth: side, cameraWidth: metrics.cameraWidth, screenWidth: metrics.screenWidth
        )
        panel.update(presentation, visible: visible)
        if isOpen { panel.show(reduceMotion ? nil : voiceBeat.picture) }
        let size = SizeRules.island(
            mode: presentation.mode, magnification: presentation.isHovering ? light.hover.magnification : 1,
            sideWidth: side, cameraWidth: metrics.cameraWidth, barHeight: metrics.barHeight, screenWidth: metrics.screenWidth,
            panelHeight: isOpen ? panel.height(mode: presentation.mode, width: width, limit: metrics.panelLimit) : 0
        )
        let before = stage.animator.target, wasOpen = stage.isOpen
        if size != before || isOpen != wasOpen {
            self.stage?.isOpen = isOpen
            if reduceMotion {
                self.stage?.animator.jump(to: size)
            } else {
                self.stage?.animator.move(to: size, spring: light.hover == .spring && !isOpen && !wasOpen, nowMs: FrameClock.nowMs)
            }
            fitWindow(from: before, wasOpen: wasOpen)
        }
        stage.islandWindow.island.showPanel(isOpen, animated: !reduceMotion)
        takeKeyboard(presentation.isPinned)
        watchOutsideClicks(isOpen)
        onPresentation(presentation)
        tick(nowMs: FrameClock.nowMs)
    }

    /// The window is exactly as large as the notch, so that it takes no clicks from the menu bar. It grows before the
    /// notch does and shrinks after it.
    private func fitWindow(from before: IslandSize, wasOpen: Bool) {
        guard let stage else { return }
        settle?.cancel()
        settle = nil
        let target = stage.animator.target, window = stage.islandWindow, isOpen = stage.isOpen
        window.passClicks(wasOpen: wasOpen, isOpen: isOpen)
        let fitted = window.fittedSize, grows = target.width >= fitted.width && target.height >= fitted.height
        if grows || window.frame.isEmpty || reduceMotion {
            window.fit(target)
            window.ignoresMouseEvents = false
            if !isOpen { stage.lightWindow.light.trim() }
            return
        }
        window.fit(IslandSize(
            width: max(target.width, fitted.width), height: max(target.height, fitted.height),
            barWidth: target.barWidth, barScale: target.barScale
        ))
        settle = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(420))
            guard !Task.isCancelled, let self, let stage = self.stage else { return }
            stage.islandWindow.fit(target)
            stage.islandWindow.ignoresMouseEvents = false
            if !isOpen { stage.lightWindow.light.trim() }
            self.tick(nowMs: FrameClock.nowMs)
        }
    }

    private func takeKeyboard(_ takes: Bool) {
        guard let window = stage?.islandWindow, window.takesKeyboard != takes else { return }
        window.takesKeyboard = takes
        if takes {
            window.makeKey()
        } else if window.isKeyWindow {
            // The only way to give the keyboard back to the program that had it.
            window.orderOut(nil)
            window.orderFrontRegardless()
        }
    }

    private func watchOutsideClicks(_ isOpen: Bool) {
        if isOpen && outsideClicks == nil {
            outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
                MainActor.assumeIsolated { self?.send(.outsideClicked) }
            }
        } else if !isOpen, let monitor = outsideClicks {
            NSEvent.removeMonitor(monitor)
            outsideClicks = nil
        }
    }

    // MARK: - Time

    /// How often the notch has to look at the clock. Nil at rest.
    private var pace: Double? {
        if stage == nil || tracker.isAsleep { return nil }
        if presentation.mode != .shut || machine.wantsSeconds || !Set(visible).isDisjoint(with: [.rec, .stop, .last, .begun]) { return 1 }
        return Set(visible).isDisjoint(with: [.soon, .call]) ? nil : 60
    }

    private func show(_ voice: VoicePicture) {
        stage?.bar.show(voice)
        if presentation.mode != .shut && !reduceMotion { panel.show(voice) }
    }

    private func scheduleClockwork() {
        let pace = pace
        if clockwork?.timeInterval == pace { return }
        clockwork?.invalidate()
        clockwork = pace.map { pace in
            let timer = Timer(fire: Self.nextBeat(of: pace, after: Date()), interval: pace, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.timePassed() }
            }
            timer.tolerance = pace == 60 ? 1 : 0.05
            RunLoop.main.add(timer, forMode: .common)
            return timer
        }
    }

    /// Whole seconds change on the second and whole minutes on the minute, a little later to be surely over it.
    static func nextBeat(of pace: Double, after now: Date) -> Date {
        let late = pace == 60 ? 0.1 : 0.01, time = now.timeIntervalSince1970
        return Date(timeIntervalSince1970: ((time - late) / pace).rounded(.down) * pace + pace + late)
    }

    private func timePassed() {
        if clockwork?.timeInterval == 1 { perform(machine.handle(.second, settings: settings)) }
        onSecond()
        refresh()
    }

    // MARK: - Menu

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        for (title, action) in [(Phrase.settings, #selector(MenuTarget.settings)), (.quit, #selector(MenuTarget.quit))] {
            let item = NSMenuItem(title: title(settings.language), action: action, keyEquivalent: "")
            item.target = menuTarget
            menu.addItem(item)
        }
        menu.write(zip(menu.items, [ShortcutAction.settings, .quit]).map { ($0, settings.shortcuts[$1]) })
        return menu
    }

    /// Closes the panel, the settings come instead of it.
    func openSettings() {
        send(.present(.shut))
        onSettings()
    }

    private lazy var menuTarget = MenuTarget(controller: self)

    private final class MenuTarget: NSObject {
        weak var controller: NotchController?

        init(controller: NotchController) { self.controller = controller }

        @MainActor @objc func settings() { controller?.openSettings() }
        @MainActor @objc func quit() { NSApp.terminate(nil) }
    }

    // MARK: - Light

    /// What comes and goes softly. True while something is on its way.
    private func fade(_ scene: inout LightScene, isIdle: Bool, nowMs: Double) -> Bool {
        // An open panel does not answer to the pointer.
        let isAnswering = presentation.isHovering && !scene.isOpen
        hover.move(to: isAnswering, nowMs: nowMs, isStill: reduceMotion)
        outline.move(to: isAnswering || scene.isOpen, nowMs: nowMs, isStill: reduceMotion)
        seen.move(to: !isHidden, nowMs: nowMs, isStill: reduceMotion)
        presence.move(to: !isIdle, nowMs: nowMs, isStill: reduceMotion)
        (scene.hover, scene.hoverSinceMs) = (hover.value(nowMs: nowMs), hover.sinceMs)
        (scene.outline, scene.seen) = (outline.value(nowMs: nowMs), seen.value(nowMs: nowMs))
        scene.presence = presence.value(nowMs: nowMs)
        return [hover, outline, seen, presence].contains { $0.isRunning(nowMs: nowMs) }
    }

    /// The light of the state, or of the one that is on its way out, over that of the notch at rest.
    private func light(_ scene: inout LightScene, _ settings: inout LightSettings, isIdle: Bool) {
        var rest = StateID.idle.spec.color
        if scene.isHovering { rest = rest.mixed(with: Palette.white, scene.hover / max(scene.hover, scene.outline)) }
        if isIdle && scene.presence <= 0 { return scene.colors = [rest] }
        shine.light(&scene, &settings)
        // A flash lights the whole outline up at once, and it has the colour of the state from the first frame on.
        if !isIdle && isFlashing { return }
        // Where there was no outline there is no colour to begin with.
        let part = scene.presence + (1 - scene.presence) * (1 - scene.outline)
        if part < 1 { scene.colors = scene.colors.map { rest.mixed(with: $0, part) } }
    }

    /// Whether the flash comes again as soon as it is over.
    private func isAlarm(_ main: StateID, _ content: StateContent) -> Bool {
        content.repeatsEffect && settings.keepsLastMinuteLit && !reduceMotion && settings.burstCount(of: main) > 0
    }

    private func tick(nowMs: Double) {
        guard let stage else { return }
        let size = stage.animator.size(nowMs: nowMs), main = visibleInBar.first ?? machine.main, metrics = stage.metrics
        // Asked once: this is done for every frame.
        let content = content(main)
        var light = light, scene = LightScene(
            screenWidth: metrics.screenWidth, islandWidth: size.width, islandHeight: size.height, barHeight: metrics.barHeight
        )
        scene.isOpen = presentation.mode != .shut
        if main != .idle { shine = settings.shine(of: main, content: content) }
        let isFading = fade(&scene, isIdle: main == .idle, nowMs: nowMs)
        scene.pointer = pointer
        self.light(&scene, &light, isIdle: main == .idle)
        self.scene = scene

        if tracker.isAsleep {
            stage.lightWindow.light.film.stop()
            stage.clock.isRunning = false
            return
        }
        let isAlarm = isAlarm(main, content)
        if isAlarm, queue.wantsAnother(nowMs: nowMs, speed: light.speed), let effect = settings.burst(of: main) {
            queue.fire(count: 1, effect: effect, colors: settings.burstColors(of: main, content: content), nowMs: nowMs)
        }
        let frame = LightComposer.frame(scene, light, bursts: &queue, nowMs: nowMs, hoverSeed: hoverSeed)
        let target = stage.animator.target, isMoving = stage.animator.isRunning(nowMs: nowMs) || isFading || isAlarm
        let film = stage.lightWindow.light.film
        if frame.isLoop && !isMoving {
            film.play(LightFilm.Take(scene: scene, settings: light))
        } else {
            film.stop()
        }
        let isTicking = isMoving || frame.needsNextFrame && !frame.isLoop
        stage.bar.isInStep = isTicking
        stage.lightWindow.light.show(
            frame, target: CGSize(width: target.width, height: target.height), nowMs: nowMs, isTicking: isTicking
        )
        stage.islandWindow.island.arrange(
            size, panelSize: CGSize(width: target.width, height: max(0, target.height - metrics.barHeight)),
            barHeight: metrics.barHeight, radius: frame.geometry.radius
        )
        stage.clock.isRunning = isTicking
    }
}
