import AppKit
import HintCore
import IthildinKit
import NotchCore

/// One card: a question and its answer, as in a terminal.
@MainActor
final class HintCardView: NSView {
    var onPin: (Bool) -> Void = { _ in }
    var onClose: () -> Void = {}
    var onHover: (Bool) -> Void = { _ in }

    private(set) var card: HintCard
    private var style: CardStyle
    private var text: CardText
    private let timer = HintTimerLayer()
    private let pin = CardButton(.pin), cross = CardButton(.close)
    private let isStill: Bool
    var isFolded = false { didSet { if isFolded != oldValue { needsDisplay = true } } }

    /// The shortcut of the pin is about this one.
    var isLatest = false { didSet { if isLatest != oldValue { describe() } } }

    var height: Double { text.height }
    var foldedHeight: Double { text.foldedHeight }

    /// `hasButtons`: false for the sample in the settings.
    init(_ card: HintCard, style: CardStyle, width: Double, isStill: Bool = false, hasButtons: Bool = true) {
        (self.card, self.style, self.isStill) = (card, style, isStill)
        text = CardText(card, style, width: width)
        super.init(frame: CGRect(x: 0, y: 0, width: width, height: text.height))
        wantsLayer = true
        (layerContentsRedrawPolicy, layerContentsPlacement) = (.onSetNeedsDisplay, .topLeft)
        layer?.cornerRadius = CardMetrics.radius
        layer?.borderWidth = CardMetrics.border
        layer?.borderColor = NSColor(CardMetrics.rim).cgColor
        layer?.backgroundColor = NSColor(CardMetrics.ground).cgColor
        layer?.masksToBounds = false
        layer?.addSublayer(timer.layer)
        if hasButtons {
            pin.onPress = { [weak self] in if let self { onPin(!self.card.isPinned) } }
            cross.onPress = { [weak self] in self?.onClose() }
            addSubview(pin)
            addSubview(cross)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self))
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        describe()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    /// Another word, another status, or other settings. True when the height is another one.
    @discardableResult
    func show(_ new: HintCard, style: CardStyle, width: Double) -> Bool {
        let before = (text.height, text.foldedHeight)
        let isSameText = new.question == card.question && new.body == card.body && new.status == card.status && style == self.style && width == frame.width
        let isSamePin = new.isPinned == card.isPinned
        (card, self.style) = (new, style)
        if !isSameText {
            text = CardText(new, style, width: width)
            needsDisplay = true
        }
        if !isSameText || !isSamePin { describe() }
        needsLayout = true
        return before != (text.height, text.foldedHeight)
    }

    /// Nil until the answer is whole.
    var finishedText: String? {
        switch card.status {
        case .waiting, .writing: nil
        case .done, .none, .limit, .trouble: text.spoken
        }
    }

    /// The Mac has slept.
    func restartTimer() {
        timer.forget()
        needsLayout = true
    }

    private func describe() {
        pin.isOn = card.isPinned
        (pin.color, cross.color) = (style.color, style.color)
        let pinTitle = (card.isPinned ? Phrase.unpinCard : .pinCard)(style.lang)
        pin.setAccessibilityLabel(pinTitle)
        cross.setAccessibilityLabel(Phrase.closeCard(style.lang))
        pin.toolTip = [pinTitle, isLatest ? style.pinKey : nil].compactMap(\.self).joined(separator: " ")
        cross.toolTip = Phrase.closeCard(style.lang) + (style.clearKey.map { ". " + Phrase.keyClear(style.lang) + " " + $0 } ?? "")
        setAccessibilityLabel(text.spoken)
    }

    override func layout() {
        super.layout()
        let button = CardMetrics.button, y = CardMetrics.border + CardMetrics.buttonTop, right = bounds.width - CardMetrics.border - CardMetrics.buttonSide
        cross.frame = CGRect(x: right - button, y: y, width: button, height: button)
        pin.frame = CGRect(x: right - 2 * button, y: y, width: button, height: button)
        let left = CardMetrics.border + CardMetrics.side
        timer.layer.position = CGPoint(x: left, y: bounds.height - CardMetrics.border - CardMetrics.timerBottom - CardMetrics.timerHeight)
        let isWaiting = CardText.body(of: card, style).isWaiting
        timer.show(HintTimerLayer.Look(
            width: bounds.width - 2 * left, color: style.color, glow: style.glow, timer: card.timer, lifeSeconds: style.lifeSeconds, isWaiting: isWaiting
        ), isStill: isStill)
    }

    override func draw(_ dirtyRect: NSRect) { text.draw(isFolded: isFolded) }

    override func mouseEntered(with event: NSEvent) { onHover(true) }
    override func mouseExited(with event: NSEvent) { onHover(false) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The pin and the cross in the corner of a card.
private final class CardButton: NSView {
    enum Sign { case pin, close }

    var onPress: () -> Void = {}
    var isOn = false { didSet { if isOn != oldValue { needsDisplay = true } } }
    var color = Palette.hint { didSet { if color != oldValue { needsDisplay = true } } }
    private let sign: Sign
    private var isHovering = false { didSet { needsDisplay = true } }

    init(_ sign: Sign) {
        self.sign = sign
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        if isHovering {
            NSColor(RGBA(hex: 0xffffff, alpha: 28.0 / 255)).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: CardMetrics.radius, yRadius: CardMetrics.radius).fill()
        }
        let path = NSBezierPath(), (size, box) = sign == .pin ? (14.0, 16.0) : (12.0, 14.0), scale = size / box
        func move(_ x: Double, _ y: Double) { path.move(to: CGPoint(x: x, y: y)) }
        func line(_ x: Double, _ y: Double) { path.line(to: CGPoint(x: x, y: y)) }
        switch sign {
        case .pin:
            move(5.5, 2); line(10.5, 2); line(9.8, 6.6); line(12.5, 9); line(3.5, 9); line(6.2, 6.6)
            path.close()
            move(8, 9); line(8, 14.2)
        case .close:
            move(2, 2); line(12, 12)
            move(12, 2); line(2, 12)
        }
        var place = AffineTransform(translationByX: (bounds.width - size) / 2, byY: (bounds.height - size) / 2)
        place.scale(scale)
        path.transform(using: place)
        path.lineWidth = 1.5 * scale
        path.lineJoinStyle = .round
        NSColor(isOn ? color : isHovering ? Palette.white : CardMetrics.source).setStroke()
        path.stroke()
    }

    override func mouseEntered(with event: NSEvent) { isHovering = true }
    override func mouseExited(with event: NSEvent) { isHovering = false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) { if bounds.contains(convert(event.locationInWindow, from: nil)) { onPress() } }

    override func accessibilityPerformPress() -> Bool {
        onPress()
        return true
    }
}
