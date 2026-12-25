import AppKit
import IthildinKit
import LightCore
import NotchCore

/// Which flash belongs to which part.
struct BurstChoice: Equatable {
    var common = BurstEffect.rays
    var byPart: [Part: BurstEffect] = [:]
    var isRandom = false

    func effect(for state: StateID) -> BurstEffect {
        if isRandom { return BurstEffect.allCases.randomElement() ?? common }
        return state.spec.part.flatMap { byPart[$0] } ?? common
    }
}

/// Holds the notch together: the states come in, the windows, the light and the pointer live here.
@MainActor
final class NotchController {
    var settings = Settings() { didSet { refresh() } }
    var light = LightSettings() { didSet { refresh() } }
    var bursts = BurstChoice()
    /// The endless flashes of the last minute stop after a click.
    private(set) var isAlarmSilenced = false

    private(set) var active: [StateID] = [.idle]
    private(set) var visible: [StateID] = []
    var presentation: Presentation { machine.presentation }
    /// Called after every opening and closing.
    var onPresentation: (Presentation) -> Void = { _ in }

    let tracker: ScreenTracker
    private let panel: any IslandPanel
    private var content: (StateID) -> StateContent = { _ in StateContent() }
    private var machine = NotchMachine()
    private var stage: Stage?
    private var queue = BurstQueue()
    private var pointer = 0.0
    private let hoverSeed = BurstQueue.randomSeed()
    private var timers: [NotchTimer: Task<Void, Never>] = [:]
    private var repeats: Timer?
    private var settle: Task<Void, Never>?
    private var outsideClicks: Any?

    /// Everything that belongs to one screen.
    private struct Stage {
        let metrics: NotchMetrics
        let lightWindow: LightWindow
        let islandWindow: IslandWindow
        let bar: BarView
        let clock: FrameClock
        var animator: IslandAnimator
    }

    init(panel: any IslandPanel = EmptyPanel(), tracker: ScreenTracker = ScreenTracker()) {
        self.panel = panel
        self.tracker = tracker
        light.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        tracker.onChange = { [weak self] in self?.screenChanged() }
        buildStage()
    }

    var clock: FrameClock? { stage?.clock }
    var film: LightFilm? { stage?.lightWindow.light.film }

    // MARK: - States

    /// Shows new states, the newest first. `mode` opens the notch at once, `flashes` lights the news up.
    func show(_ active: [StateID], mode: NotchMode? = nil, flashes: Bool = true, content: @escaping (StateID) -> StateContent) {
        self.active = active
        self.content = content
        if active.contains(.last) { isAlarmSilenced = false }
        if let mode { perform(machine.handle(.present(mode), settings: settings)) }
        refresh()
        if flashes, let news = active.first, let part = news.spec.part, settings.enabledParts.contains(part), news.spec.bursts > 0 {
            fire(news, count: visible.first == news ? news.spec.bursts : 1)
        }
    }

    func fire(_ state: StateID, count: Int, effect: BurstEffect? = nil) {
        if light.reduceMotion { return }
        queue.fire(
            count: count, effect: effect ?? bursts.effect(for: state), colors: colors(of: state), nowMs: FrameClock.nowMs
        )
        stage?.clock.isRunning = true
    }

    /// A click inside the panel keeps it open.
    func panelInteraction() { send(.panelInteraction) }

    /// The content of the panel has a new size.
    func panelSizeChanged() { refresh() }

    private func colors(of state: StateID) -> [RGBA] { content(state).lightColors ?? [state.spec.color] }

    // MARK: - Input

    func send(_ input: NotchInput) {
        let before = machine.presentation
        perform(machine.handle(input, settings: settings))
        if input == .barClicked { isAlarmSilenced = true }
        if machine.presentation != before || input == .barClicked { refresh() }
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
            }
        }
    }

    private func pointerChanged(_ change: IslandView.Pointer) {
        switch change {
        case .entered: send(.pointerEntered)
        case .exited: send(.pointerExited)
        case .moved(let place): pointer = place
        case .clickedBar: send(.barClicked)
        }
    }

    // MARK: - Windows

    private func screenChanged() {
        if tracker.metrics != stage?.metrics { buildStage() }
        refresh()
    }

    private func buildStage() {
        if let stage {
            stage.clock.invalidate()
            stage.lightWindow.light.film.stop()
            stage.lightWindow.close()
            stage.islandWindow.close()
        }
        stage = nil
        guard let metrics = tracker.metrics else { return }
        let bar = BarView(barHeight: metrics.barHeight, scale: metrics.scale, reduceMotion: light.reduceMotion)
        let lightWindow = LightWindow(metrics: metrics)
        let islandWindow = IslandWindow(metrics: metrics, bar: bar, panel: panel)
        islandWindow.island.onPointer = { [weak self] in self?.pointerChanged($0) }
        islandWindow.onEscape = { [weak self] in self?.send(.escape) }
        let clock = FrameClock(view: lightWindow.light)
        clock.onTick = { [weak self] in self?.tick(nowMs: $0) }
        let size = SizeRules.island(
            mode: .shut, magnification: 1, sideWidth: 0, cameraWidth: metrics.cameraWidth, barHeight: metrics.barHeight,
            screenWidth: metrics.screenWidth, panelHeight: 0
        )
        stage = Stage(
            metrics: metrics, lightWindow: lightWindow, islandWindow: islandWindow, bar: bar, clock: clock,
            animator: IslandAnimator(size: size)
        )
        refresh()
        lightWindow.orderFrontRegardless()
        islandWindow.orderFrontRegardless()
    }

    private var isHidden: Bool {
        settings.hidesInFullScreen && tracker.isFullScreen && presentation.mode == .shut && !presentation.isHovering
    }

    /// Takes the states and the mode to the windows. The size moves there by itself.
    private func refresh() {
        guard let stage else { return }
        let presentation = presentation, metrics = stage.metrics, isOpen = presentation.mode != .shut
        visible = Ordering.visible(active, settings)
        stage.bar.show(isHidden ? .empty : Ordering.bar(visible, content: content))

        let side = stage.bar.sideWidth
        let width = SizeRules.openWidth(
            mode: presentation.mode, sideWidth: side, cameraWidth: metrics.cameraWidth, screenWidth: metrics.screenWidth
        )
        panel.update(mode: presentation.mode, visible: visible)
        let size = SizeRules.island(
            mode: presentation.mode, magnification: presentation.isHovering ? light.hover.magnification : 1,
            sideWidth: side, cameraWidth: metrics.cameraWidth, barHeight: metrics.barHeight,
            screenWidth: metrics.screenWidth, panelHeight: isOpen ? panel.height(mode: presentation.mode, width: width) : 0
        )
        let wasOpen = stage.animator.target.height > metrics.barHeight * 1.5
        if light.reduceMotion {
            self.stage?.animator.jump(to: size)
        } else {
            self.stage?.animator.move(to: size, spring: light.hover == .spring && !isOpen && !wasOpen, nowMs: FrameClock.nowMs)
        }
        stage.islandWindow.island.showPanel(isOpen, animated: !light.reduceMotion)
        fitWindow(isOpen: isOpen, wasOpen: wasOpen)
        takeKeyboard(presentation.isPinned)
        watchOutsideClicks(isOpen)
        scheduleRepeats()
        onPresentation(presentation)
        tick(nowMs: FrameClock.nowMs)
    }

    /// The window grows before the notch does and shrinks after it.
    private func fitWindow(isOpen: Bool, wasOpen: Bool) {
        guard let stage else { return }
        settle?.cancel()
        settle = nil
        let target = stage.animator.target
        let fits = target.barWidth * 1.25 >= stage.islandWindow.frame.width
        if isOpen && !(wasOpen && target.height < stage.islandWindow.frame.height) || !isOpen && !wasOpen && fits {
            stage.islandWindow.fit(target, isOpen: isOpen)
            return
        }
        settle = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(420))
            guard !Task.isCancelled, let self, let stage = self.stage else { return }
            stage.islandWindow.fit(target, isOpen: isOpen)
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

    /// A question flashes again until it is answered.
    private func scheduleRepeats() {
        let seconds = visible.first?.spec.repeatSeconds.map(Double.init)
        if repeats?.timeInterval == seconds { return }
        repeats?.invalidate()
        repeats = seconds.map { seconds in
            Timer.scheduledTimer(withTimeInterval: seconds, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let main = self.visible.first else { return }
                    self.fire(main, count: 1)
                }
            }
        }
    }

    // MARK: - Light

    private func tick(nowMs: Double) {
        guard let stage else { return }
        let size = stage.animator.size(nowMs: nowMs), main = visible.first ?? .idle, metrics = stage.metrics
        var scene = LightScene(
            screenWidth: metrics.screenWidth, islandWidth: size.width, islandHeight: size.height, barHeight: metrics.barHeight
        )
        scene.isOpen = presentation.mode != .shut
        scene.isHovering = presentation.isHovering
        scene.isHidden = isHidden
        scene.pointer = pointer
        scene.motion = main.spec.motion
        scene.progress = content(main).progress ?? 0.5
        scene.colors = main == .idle && scene.isHovering ? [Palette.white] : colors(of: main)

        if tracker.isAsleep {
            stage.lightWindow.light.film.stop()
            stage.clock.isRunning = false
            return
        }
        let isAlarm = main == .last && !isAlarmSilenced && !light.reduceMotion
        if isAlarm && queue.wantsAnother(nowMs: nowMs, speed: light.speed) {
            queue.fire(count: 1, effect: bursts.effect(for: .last), colors: colors(of: .last), nowMs: nowMs)
        }
        let frame = LightComposer.frame(scene, light, bursts: &queue, nowMs: nowMs, hoverSeed: hoverSeed)
        let target = stage.animator.target, isMoving = stage.animator.isRunning(nowMs: nowMs) || isAlarm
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
