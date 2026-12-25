import AppKit
import ImageIO
import IthildinKit
import LightCore
import NotchCore
import UniformTypeIdentifiers

/// Paints the top of a screen into a file with the same code that paints the real one. Needs no permission.
@MainActor
enum SnapshotCommand {
    static func run(_ options: LaunchOptions, path: String, panel: any IslandPanel = EmptyPanel()) throws {
        let metrics = NotchMetrics(
            screenWidth: options.screenWidth, cameraWidth: options.cameraWidth, barHeight: options.barHeight, scale: options.scale
        )
        let visible = Ordering.visible(options.states, Settings()), main = visible.first ?? .idle
        let bar = BarView(barHeight: metrics.barHeight, scale: options.scale)
        bar.show(Ordering.bar(visible, content: options.content), isPlaying: false)
        bar.freeze(tick: options.tick)

        let mode = options.mode, isOpen = mode != .shut
        let hovering = options.isHovering && !isOpen
        panel.update(mode: mode, visible: visible)
        let width = SizeRules.openWidth(
            mode: mode, sideWidth: bar.sideWidth, cameraWidth: metrics.cameraWidth, screenWidth: metrics.screenWidth
        )
        let panelHeight = isOpen ? panel.height(mode: mode, width: width) : 0
        let size = SizeRules.island(
            mode: mode, magnification: hovering ? options.hover.magnification : 1, sideWidth: bar.sideWidth,
            cameraWidth: metrics.cameraWidth, barHeight: metrics.barHeight, screenWidth: metrics.screenWidth, panelHeight: panelHeight
        )

        var scene = LightScene(
            screenWidth: metrics.screenWidth, islandWidth: size.width, islandHeight: size.height, barHeight: metrics.barHeight
        )
        scene.isOpen = isOpen
        scene.isHovering = hovering
        scene.motion = main.spec.motion
        scene.progress = options.content(of: main).progress ?? 0.5
        let colors = options.content(of: main).lightColors ?? [main.spec.color]
        scene.colors = main == .idle && hovering ? [Palette.white] : colors
        // The same picture every time.
        let seed = (0..<120).map { (Double($0) * 0.618034).truncatingRemainder(dividingBy: 1) }
        var queue = BurstQueue()
        if let burst = options.burst { queue.fire(count: 1, effect: burst, colors: colors, nowMs: 0, seed: { seed }) }
        let frame = LightComposer.frame(scene, options.lightSettings, bursts: &queue, nowMs: options.timeMs, hoverSeed: seed)

        let canvas = CGSize(width: metrics.screenWidth, height: options.height ?? (size.height + 90).rounded(.up))
        let context = try makeContext(canvas, scale: options.scale)
        guard Backdrop.draw(options.backdrop, in: context, size: canvas) else {
            throw LaunchOptions.Problem(message: "cannot read \(options.backdrop)")
        }
        guard let base = context.data else { return }
        let pixels = PixelCanvas(
            base: base, bytesPerRow: context.bytesPerRow, width: context.width, height: context.height, scale: options.scale, origin: .zero
        )
        for primitive in frame.flattened(ms: options.timeMs) {
            LightRenderer.draw(primitive, in: context, canvas: pixels, screenWidth: metrics.screenWidth)
        }
        context.translateBy(x: (metrics.screenWidth - size.width) / 2, y: 0)
        if isOpen {
            panel.view.wantsLayer = true
            panel.view.frame = CGRect(x: 0, y: 0, width: size.width, height: panelHeight)
            panel.view.layoutSubtreeIfNeeded()
            context.saveGState()
            context.translateBy(x: 0, y: metrics.barHeight)
            panel.view.layer?.render(in: context)
            context.restoreGState()
        }
        bar.frame = CGRect(x: 0, y: 0, width: size.width, height: size.height)
        bar.arrange(viewWidth: size.width, barWidth: size.barWidth, scale: size.barScale)
        bar.render(in: context)
        try write(context, to: path)
    }

    private static func makeContext(_ size: CGSize, scale: Double) throws -> CGContext {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
            data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { throw LaunchOptions.Problem(message: "a picture of this size cannot be made") }
        context.translateBy(x: 0, y: (size.height * scale).rounded(.down))
        context.scaleBy(x: scale, y: -scale)
        return context
    }

    private static func write(_ context: CGContext, to path: String) throws {
        let url = URL(fileURLWithPath: path) as CFURL
        guard let image = context.makeImage(),
              let file = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil)
        else { throw LaunchOptions.Problem(message: "cannot write \(path)") }
        CGImageDestinationAddImage(file, image, nil)
        guard CGImageDestinationFinalize(file) else { throw LaunchOptions.Problem(message: "cannot write \(path)") }
    }
}
