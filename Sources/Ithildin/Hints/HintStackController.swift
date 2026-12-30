import AppKit
import HintCore
import NotchCore

/// Keeps the cards of the hints on the screen with the notch, or on the one with the menu bar: one under another, no more than there is room for.
@MainActor
final class HintStackController {
    /// New words come many times a second. More often than this nobody can see them.
    static let pause = 0.05
    /// Cards do not fold at once when the pointer leaves: it may be on its way to the next one.
    static let foldDelay = 0.15

    private let model: IslandModel
    /// Nil without a screen.
    private let metrics: () -> NotchMetrics?
    private let forcedStillness: Bool?
    private var isStill: Bool { forcedStillness ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private(set) var window: HintWindow?
    /// The oldest first.
    private(set) var views: [HintCardView] = []
    /// Where the cards are or are on their way to, from the top of the stack.
    private(set) var layout = StackLayout()
    private var notBefore = Date.distantPast
    private var later: Task<Void, Never>?
    private var shrink: Task<Void, Never>?

    private let pointer: () -> CGPoint
    /// Where the pointer stood when a card was no longer under it. Until it moves, a card that comes back does not count.
    private var pointerLeft: CGPoint?
    /// Answers that VoiceOver has read out.
    private var announced: Set<Int> = []
    private var wake: (any NSObjectProtocol)?

    init(
        model: IslandModel, metrics: @escaping () -> NotchMetrics?, stillness: Bool? = nil, pointer: @escaping () -> CGPoint = { NSEvent.mouseLocation }
    ) {
        (self.model, self.metrics, forcedStillness, self.pointer) = (model, metrics, stillness, pointer)
        wake = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.views.forEach { $0.restartTimer() } ?? () }
        }
    }

    isolated deinit { if let wake { NSWorkspace.shared.notificationCenter.removeObserver(wake) } }

    /// The cards, the settings or the screen have changed. Not a trial of the settings: the cards are always the real ones.
    func update() {
        let wait = notBefore.timeIntervalSinceNow
        if wait <= 0 { return place() }
        if later != nil { return }
        later = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard let self, !Task.isCancelled else { return }
            later = nil
            place()
        }
    }

    private func place() {
        notBefore = Date().addingTimeInterval(Self.pause)
        let hints = model.services.hints, cards = hints.cards, style = CardStyle(settings: model.settings, services: model.services)
        guard let metrics = metrics() else { return close() }
        // The last one may still be fading away.
        if cards.isEmpty && views.isEmpty { return shrink == nil ? close() : () }
        let column = CardMetrics.column(metrics), window = window ?? makeWindow()

        let gone = views.filter { view in !cards.contains { $0.id == view.card.id } }
        views = cards.map { card in
            if let view = views.first(where: { $0.card.id == card.id }) {
                view.show(card, style: style, width: column.width)
                return view
            }
            return makeView(card, style, width: column.width, in: window)
        }
        let loose = cards.filter { !$0.isPinned }
        for view in views { (view.isLatest, view.isOnlyLoose) = (view === views.last, loose.map(\.id) == [view.card.id]) }
        let new = StackLayout.arrange(
            heights: views.map(\.height), folded: views.map(\.foldedHeight), available: column.height, hovered: cards.firstIndex(where: \.isHovered),
            pinned: Set(cards.indices.filter { cards[$0].isPinned }), minor: Set(cards.indices.filter { cards[$0].isTopic })
        )
        let dropped = new.dropped.map { views[$0] }
        (gone + dropped).forEach(fadeOut)
        fit(window, column, height: new.height)
        for place in new.places { move(views[place.index], to: place, width: column.width) }
        layout = new
        letGo(column)
        announce()
        if !dropped.isEmpty {
            views.removeAll { view in dropped.contains { $0 === view } }
            // Told a moment later: the answer to it is another round of this.
            let ids = dropped.map(\.card.id)
            Task { ids.forEach(hints.close) }
        }
    }

    /// A card may move away from under a pointer that stands still, or miss that it has left: its time would never go on.
    private func letGo(_ column: CGRect) {
        let point = pointer()
        if pointerLeft != point { pointerLeft = nil }
        for place in layout.places {
            let card = views[place.index].card, frame = CGRect(x: column.minX, y: column.maxY - place.y - place.height, width: column.width, height: place.height)
            if !card.isHovered || frame.contains(point) { continue }
            pointerLeft = point
            // Another round of this, so a moment later.
            Task { [model] in model.services.hints.hover(card.id, false) }
        }
    }

    /// Once for a card, and only the whole answer.
    private func announce() {
        announced.formIntersection(views.map(\.card.id))
        for view in views {
            guard let text = view.finishedText, announced.insert(view.card.id).inserted else { continue }
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
                .announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue
            ])
        }
    }

    // MARK: - Cards

    private func makeView(_ card: HintCard, _ style: CardStyle, width: Double, in window: HintWindow) -> HintCardView {
        let view = HintCardView(card, style: style, width: width, isStill: isStill), id = card.id
        view.onPin = { [weak self] in self?.model.services.hints.pin(id, $0) }
        view.onClose = { [weak self] in self?.model.services.hints.close(id) }
        view.onHover = { [weak self] isOver in
            guard let self else { return }
            if isOver && pointerLeft == pointer() { return }
            if !isOver { notBefore = Date().addingTimeInterval(Self.foldDelay) }
            model.services.hints.hover(id, isOver)
        }
        view.alphaValue = 0
        // Not yet in any place: it appears where it belongs.
        view.frame.origin.y = -1
        window.contentView?.addSubview(view)
        return view
    }

    private func move(_ view: HintCardView, to place: StackLayout.Place, width: Double) {
        let isNew = view.frame.minY < 0
        view.isFolded = place.isFolded
        view.setFrameSize(CGSize(width: width, height: place.height))
        let origin = CGPoint(x: 0, y: place.y)
        if isNew || isStill { view.setFrameOrigin(origin) }
        if isStill { return view.alphaValue = 1 }
        if isNew { animate(CardMetrics.fadeSeconds) { view.animator().alphaValue = 1 } }
        if view.frame.origin != origin {
            // The buttons go away from under the pointer.
            view.tips.close()
            animate(CardMetrics.moveSeconds, CAMediaTimingFunction(controlPoints: 0.3, 1, 0.4, 1)) { view.animator().setFrameOrigin(origin) }
        }
    }

    private func fadeOut(_ view: HintCardView) {
        (view.onHover, view.onPin, view.onClose) = ({ _ in }, { _ in }, {})
        view.tips.close()
        if isStill { return view.removeFromSuperview() }
        animate(CardMetrics.fadeSeconds) { view.animator().alphaValue = 0 }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(CardMetrics.fadeSeconds))
            view.removeFromSuperview()
            self?.window?.invalidateShadow()
        }
    }

    private func animate(_ seconds: Double, _ timing: CAMediaTimingFunction? = nil, _ change: () -> Void) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = seconds
            if let timing { context.timingFunction = timing }
            change()
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.window?.invalidateShadow() ?? () }
        }
    }

    // MARK: - Window

    private func makeWindow() -> HintWindow {
        let window = HintWindow()
        self.window = window
        return window
    }

    /// Exactly the stack, so that a click beside it gets to the program under it. It grows before the cards move and shrinks
    /// after that.
    private func fit(_ window: HintWindow, _ column: CGRect, height: Double) {
        shrink?.cancel()
        shrink = nil
        let height = min(height.rounded(.up), column.height)
        func frame(_ height: Double) -> CGRect { CGRect(x: column.minX, y: column.maxY - height, width: column.width, height: height) }
        let isSmaller = height < window.frame.height && !isStill
        if !isSmaller { window.setFrame(frame(height), display: false) }
        if height > 0 && !window.isVisible { window.orderFrontRegardless() }
        window.invalidateShadow()
        if !isSmaller && height > 0 { return }
        shrink = Task { [weak self, isStill] in
            if !isStill { try? await Task.sleep(for: .seconds(CardMetrics.moveSeconds)) }
            guard let self, !Task.isCancelled else { return }
            if height == 0 { return close() }
            window.setFrame(frame(height), display: false)
            window.invalidateShadow()
        }
    }

    /// Without cards there is no window.
    func close() {
        shrink?.cancel()
        shrink = nil
        views.forEach { $0.removeFromSuperview() }
        (views, layout) = ([], StackLayout())
        window?.close()
        window = nil
    }
}
