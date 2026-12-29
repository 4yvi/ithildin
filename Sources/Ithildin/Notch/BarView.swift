import AppKit
import IthildinKit
import NotchCore
import PixelCore

/// The strip at the height of the menu bar: icons on the left of the camera, their values on the right.
@MainActor
final class BarView: NSView {
    private static let padding = 11.0, gap = 8.0, innerGap = 6.0, markSize = 15.0

    private let content = CALayer(), left = CALayer(), right = CALayer()
    private let scale, barHeight: Double
    private let reduceMotion: Bool
    private var icons: [PixelLayer] = []
    /// The icon of a recording and the columns of its equalizer move with the voices, not with the time. With reduced
    /// motion they are drawn once like the others: standing at silence they would say that nothing is heard.
    private var microphones: [PixelLayer] = [], columns: [PixelLayer] = []
    private var voice = VoicePicture.rest
    private var texts: [CATextLayer] = []
    private var isPlaying = false
    /// Whether the light is being painted on every tick at the moment.
    var isInStep = false {
        didSet {
            // The tick is drawn once and must not start again.
            if isInStep != oldValue && isPlaying { icons.filter(\.repeats).forEach { $0.play(inStep: isInStep) } }
        }
    }
    private(set) var layout = BarLayout.empty
    private(set) var leftWidth = 0.0, rightWidth = 0.0

    init(barHeight: Double, scale: Double, reduceMotion: Bool = false) {
        self.barHeight = barHeight
        self.scale = scale
        self.reduceMotion = reduceMotion
        super.init(frame: CGRect(x: 0, y: 0, width: 100, height: barHeight))
        let root = CALayer()
        root.isGeometryFlipped = true
        layer = root
        wantsLayer = true
        content.anchorPoint = CGPoint(x: 0.5, y: 0)
        for group in [left, right] {
            group.anchorPoint = .zero
            content.addSublayer(group)
        }
        root.addSublayer(content)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    // MARK: - VoiceOver

    /// Opens and closes the notch, as a click does.
    var onPress: () -> Void = {}

    /// Says in words what the icons show.
    func describe(_ states: [StateContent], isOpen: Bool, lang: Lang) {
        let words = states.map { state in
            [state.title, state.detail, state.quote?.text ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
        }
        let label = words.isEmpty ? Phrase.notchAtRest(lang) : words.joined(separator: ". ")
        if accessibilityLabel() != label { setAccessibilityLabel(label) }
        setAccessibilityHelp((isOpen ? Phrase.closeNotch : .openNotch)(lang))
        setAccessibilityExpanded(isOpen)
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }

    override func accessibilityPerformPress() -> Bool {
        onPress()
        return true
    }

    /// Clicks go to the island.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// How wide each side has to be. Zero when there is nothing to show.
    var sideWidth: Double {
        layout.icons.isEmpty ? 0 : SizeRules.side(left: leftWidth, right: rightWidth)
    }

    func show(_ layout: BarLayout, isPlaying: Bool = true) {
        if layout == self.layout || changeTexts(to: layout) { return }
        self.layout = layout
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        left.sublayers = nil
        right.sublayers = nil
        (icons, microphones, columns) = ([], [], [])
        texts = []

        var x = Self.padding
        // The microphone of the hints stands before those that had no room.
        let first = layout.icons.firstIndex { $0.state.spec.part != .hint }
        for (index, icon) in layout.icons.enumerated() {
            if index == first && layout.overflow > 0 {
                x += addText("+\(layout.overflow)", size: 12, weight: .medium, color: Palette.dim, to: left, x: x) + Self.gap
            }
            var key = PixelImages.Key(art: icon.art, mode: icon.mode, size: icon.size, color: icon.color, scale: iconScale)
            if (icon.state == .rec || icon.state == .hear) && !reduceMotion {
                key.mode = "voice"
                microphones.append(addLayer(key, to: left, x: x))
            } else {
                icons.append(addLayer(key, to: left, x: x))
            }
            x += icon.size + Self.gap
        }
        leftWidth = layout.icons.isEmpty ? 0 : (x - Self.gap + Self.padding).rounded()

        x = Self.padding
        for value in layout.values {
            if let code = Self.letters(value), let width = Letters.width(code) {
                _ = addLayer(PixelImages.Key(letters: code, size: Letters.boxSize, color: value.color, scale: iconScale), to: right, x: x)
                x += width
            } else if let text = value.text, !text.isEmpty {
                x += addText(text, size: 13, weight: value.isBold ? .semibold : .medium, color: value.color, to: right, x: x)
                if value.mark != nil { x += Self.innerGap }
            }
            if let mark = value.mark {
                addMark(PixelImages.Key(mark: mark, size: Self.markSize, color: value.color, scale: iconScale), x: x)
                x += Self.markSize
            }
            x += Self.gap
        }
        rightWidth = layout.values.isEmpty ? 0 : (x - Self.gap + Self.padding).rounded()
        drawVoice()
        CATransaction.commit()
        self.isPlaying = isPlaying && !reduceMotion
        if self.isPlaying { icons.forEach { $0.play(inStep: isInStep) } }
    }

    func show(_ voice: VoicePicture) {
        if voice == self.voice { return }
        self.voice = voice
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        drawVoice()
        CATransaction.commit()
    }

    private func drawVoice() {
        microphones.forEach { $0.show(tick: voice.frame) }
        for (column, height) in zip(columns, voice.heights) { column.show(tick: height - 1) }
    }

    /// A clock that ticks: only the digits are new and they are all of one width, so the icons go on as they were.
    private func changeTexts(to new: BarLayout) -> Bool {
        var old = layout
        guard new.values.count == old.values.count else { return false }
        for index in old.values.indices {
            guard Self.shape(old.values[index].text) == Self.shape(new.values[index].text) else { return false }
            old.values[index].text = new.values[index].text
        }
        guard old == new else { return false }
        layout = new
        let words = new.values.filter { Self.letters($0) == nil }.compactMap(\.text).filter { !$0.isEmpty }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (layer, text) in zip(texts.suffix(words.count), words) {
            guard let string = (layer.string as? NSAttributedString)?.mutableCopy() as? NSMutableAttributedString else { continue }
            string.mutableString.setString(text)
            layer.string = string
        }
        CATransaction.commit()
        return true
    }

    /// The code of the country is written in pixels like its flag, everything else in the font of the system.
    private static func letters(_ value: BarValue) -> String? {
        value.state == .flag ? value.text.flatMap { Letters.width($0) == nil ? nil : $0 } : nil
    }

    private static func shape(_ text: String?) -> String? { text.map { String($0.map { $0.isNumber ? "0" : $0 }) } }

    func arrange(viewWidth: Double, barWidth: Double, scale: Double) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        content.bounds = CGRect(x: 0, y: 0, width: barWidth, height: barHeight)
        content.position = CGPoint(x: viewWidth / 2, y: 0)
        content.transform = CATransform3DMakeScale(scale, scale, 1)
        left.position = .zero
        right.position = CGPoint(x: barWidth - rightWidth, y: 0)
        CATransaction.commit()
    }

    /// Whether the icons of a recording follow the voices.
    var followsVoices: Bool { !microphones.isEmpty }

    /// For pictures: every icon on the same frame.
    func freeze(tick: Int) { icons.forEach { $0.show(tick: tick) } }

    /// Paints the strip into a picture whose y axis goes down.
    func render(in context: CGContext) { layer?.render(in: context) }

    /// Drawn on whole pixels of the screen. The growing notch enlarges them a little.
    private var iconScale: Double { scale }

    private func addMark(_ key: PixelImages.Key, x: Double) {
        guard key.mark == .eq && !reduceMotion else { return icons.append(addLayer(key, to: right, x: x)) }
        columns = (0..<VoicePicture.columns).map { index in
            var key = key
            key.column = index
            return addLayer(key, to: right, x: x)
        }
    }

    private func addLayer(_ key: PixelImages.Key, to group: CALayer, x: Double) -> PixelLayer {
        let icon = PixelLayer(key)
        icon.place(x: x, middleY: barHeight / 2)
        group.addSublayer(icon)
        return icon
    }

    private func addText(
        _ text: String, size: Double, weight: NSFont.Weight, color: RGBA, to group: CALayer, x: Double
    ) -> Double {
        let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        let color = CGColor(srgbRed: color.r, green: color.g, blue: color.b, alpha: color.a)
        let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        let width = string.size().width, height = ceil(font.ascender - font.descender)
        let layer = CATextLayer()
        layer.string = string
        layer.contentsScale = scale * 1.5
        layer.frame = CGRect(x: x, y: ((barHeight - height) / 2 * scale).rounded() / scale, width: ceil(width) + 2, height: height)
        group.addSublayer(layer)
        texts.append(layer)
        return width
    }
}
