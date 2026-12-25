import AppKit
import IthildinKit
import NotchCore

/// The strip at the height of the menu bar: icons on the left of the camera, their values on the right.
@MainActor
final class BarView: NSView {
    private static let padding = 11.0, gap = 8.0, innerGap = 6.0, markSize = 15.0

    private let content = CALayer(), left = CALayer(), right = CALayer()
    private let scale, barHeight: Double
    private let reduceMotion: Bool
    private var icons: [PixelLayer] = []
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

    /// Clicks go to the island.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// How wide each side has to be. Zero when there is nothing to show.
    var sideWidth: Double {
        layout.icons.isEmpty ? 0 : SizeRules.side(left: leftWidth, right: rightWidth)
    }

    func show(_ layout: BarLayout, isPlaying: Bool = true) {
        if layout == self.layout { return }
        self.layout = layout
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        left.sublayers = nil
        right.sublayers = nil
        icons = []

        var x = Self.padding
        if layout.overflow > 0 {
            x += addText("+\(layout.overflow)", size: 12, weight: .medium, color: Palette.dim, to: left, x: x) + Self.gap
        }
        for icon in layout.icons {
            addIcon(PixelImages.Key(art: icon.art, mode: icon.mode, size: icon.size, color: icon.color, scale: iconScale), to: left, x: x)
            x += icon.size + Self.gap
        }
        leftWidth = layout.icons.isEmpty ? 0 : (x - Self.gap + Self.padding).rounded()

        x = Self.padding
        for value in layout.values {
            if let text = value.text, !text.isEmpty {
                x += addText(text, size: 13, weight: value.isBold ? .semibold : .medium, color: value.color, to: right, x: x)
                if value.mark != nil { x += Self.innerGap }
            }
            if let mark = value.mark {
                addIcon(PixelImages.Key(mark: mark, size: Self.markSize, color: value.color, scale: iconScale), to: right, x: x)
                x += Self.markSize
            }
            x += Self.gap
        }
        rightWidth = layout.values.isEmpty ? 0 : (x - Self.gap + Self.padding).rounded()
        CATransaction.commit()
        self.isPlaying = isPlaying && !reduceMotion
        if self.isPlaying { icons.forEach { $0.play(inStep: isInStep) } }
    }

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

    /// For pictures: every icon on the same frame.
    func freeze(tick: Int) { icons.forEach { $0.show(tick: tick) } }

    /// Paints the strip into a picture whose y axis goes down.
    func render(in context: CGContext) { layer?.render(in: context) }

    /// Drawn on whole pixels of the screen. The growing notch enlarges them a little.
    private var iconScale: Double { scale }

    private func addIcon(_ key: PixelImages.Key, to group: CALayer, x: Double) {
        let icon = PixelLayer(key)
        icon.place(x: x, middleY: barHeight / 2)
        group.addSublayer(icon)
        icons.append(icon)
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
        return width
    }
}
