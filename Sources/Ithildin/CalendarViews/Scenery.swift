import AppKit
import IthildinKit
import PixelCore
import SwiftUI

/// Stars that stay where they are while the drawing moves.
struct Stars: View {
    var body: some View {
        ZStack {
            StarField(tile: CGSize(width: 170, height: 74), shift: CGPoint(x: 20, y: 4)).fill(Color(hex: 0x777777))
            StarField(tile: CGSize(width: 230, height: 60), shift: CGPoint(x: 90, y: 22)).fill(Color(hex: 0x555555))
            StarField(tile: CGSize(width: 290, height: 92), shift: CGPoint(x: 150, y: -14)).fill(Color(hex: 0x666666))
        }
        .padding(.horizontal, -PanelRoot.side)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private struct StarField: Shape {
        var tile: CGSize
        var shift: CGPoint

        func path(in rect: CGRect) -> Path {
            Path { path in
                for y in stride(from: shift.y + tile.height / 2 - tile.height, to: rect.height + 2, by: tile.height) {
                    for x in stride(from: shift.x + tile.width / 2 - tile.width, to: rect.width + 2, by: tile.width) where y > -2 {
                        path.addEllipse(in: CGRect(x: x - 1.2, y: y - 1.2, width: 2.4, height: 2.4))
                    }
                }
            }
            .intersection(Path(rect))
        }
    }
}

/// The dashes under the feet of the crab.
struct Ground: View {
    var body: some View {
        ZStack(alignment: .topLeading) {
            Dashes(dash: 9, step: 18, start: 0).fill(Color(hex: 0x4b4b56)).frame(height: 2)
            Dashes(dash: 3, step: 24, start: 8).fill(Color(hex: 0x2d2d35)).frame(height: 2).offset(y: 8)
        }
        .frame(height: 16, alignment: .top)
        .allowsHitTesting(false)
    }

    private struct Dashes: Shape {
        var dash, step, start: Double

        func path(in rect: CGRect) -> Path {
            Path { path in
                for x in stride(from: start, to: rect.width, by: step) { path.addRect(CGRect(x: x, y: 0, width: dash, height: rect.height)) }
            }
        }
    }
}

/// Round and still made of squares, with a shadow and craters.
struct Planet: View {
    var radius: Double
    var color: RGBA
    var number: Int

    private var side: Int { Int((radius * 2 / 3 + 0.5).rounded(.down)) }

    var body: some View {
        if let image = PixelImages.image(Self.frame(side, number), size: Double(side * 3), color: color, scale: 2) {
            let margin = PixelImages.margin(Double(side * 3))
            Image(decorative: image, scale: 2).padding(-margin).frame(width: Double(side * 3), height: Double(side * 3))
        }
    }

    static func frame(_ side: Int, _ number: Int) -> PixelFrame {
        let n = Double(side)
        var rects: [PixelRect] = []
        for y in 0..<side {
            for x in 0..<side {
                let a = Double(x) - (n - 1) / 2, b = Double(y) - (n - 1) / 2
                if a * a + b * b > n * n / 4 { continue }
                rects.append(PixelRect(Double(x), Double(y), 1.03, 1.03))
                let isDark = (a * a + b * b) * 0.8 + (a + b) * n * 0.32 > n * n * 0.12
                if isDark || (x * 7 + y * 5 + number) % 11 == 0 {
                    rects.append(PixelRect(Double(x), Double(y), 1.03, 1.03, .fixed(Palette.black), opacity: isDark ? 0.38 : 0.22))
                }
            }
        }
        return PixelFrame(viewBox: ViewBox(0, 0, n, n), rects: rects)
    }
}

/// A shape that brightens twice a second. The system plays it, the app does nothing meanwhile.
struct Blinking: NSViewRepresentable {
    var path: @Sendable (CGRect) -> CGPath
    var color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    final class View: NSView {
        let shape = CAShapeLayer()
        var path: (CGRect) -> CGPath = { CGPath(rect: $0, transform: nil) }
        var isStill = false { didSet { play() } }
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            shape.frame = bounds
            shape.path = path(bounds)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            play()
        }

        private func play() {
            shape.removeAnimation(forKey: "blink")
            shape.opacity = 0
            if isStill || window == nil { return }
            let blink = CAKeyframeAnimation(keyPath: "opacity")
            blink.values = [0, 1]
            blink.keyTimes = [0, 0.5, 1]
            blink.calculationMode = .discrete
            blink.duration = 1
            blink.repeatCount = .infinity
            blink.preferredFrameRateRange = CAFrameRateRange(minimum: 6, maximum: 15, preferred: 10)
            shape.add(blink, forKey: "blink")
        }
    }

    func makeNSView(context: Context) -> View {
        let view = View()
        view.wantsLayer = true
        view.layer?.addSublayer(view.shape)
        return view
    }

    func updateNSView(_ view: View, context: Context) {
        view.path = path
        view.shape.fillColor = NSColor(color).cgColor
        view.isStill = reduceMotion
        view.needsLayout = true
    }
}
