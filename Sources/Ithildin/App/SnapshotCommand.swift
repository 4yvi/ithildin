import AppKit
import ImageIO
import IthildinKit
import LightCore
import NotchCore
import UniformTypeIdentifiers

/// Paints the top of a screen into a file with the same code that paints the real one. Needs no permission.
@MainActor
enum SnapshotCommand {
    static func run(_ options: LaunchOptions, path: String) throws {
        try options.checkPictureSize()
        let metrics = NotchMetrics(
            screenWidth: options.screenWidth, cameraWidth: options.cameraWidth, barHeight: options.barHeight, scale: options.scale
        )
        var scenery = options.scene
        scenery.isFrozen = true
        let world = DemoWorld(scenery)
        world.isRussian = options.settings.language == .ru
        let model = IslandModel(services: world.services, settings: options.settings), builder = model.builder
        let panel = PanelHost(model: model, dayOffset: options.dayOffset(model), selected: options.selectedEvent(model))
        // The same rules as on the screen, only without the clock.
        var machine = NotchMachine()
        _ = machine.handle(.activity(scenery.states, byUser: false), settings: options.settings)
        _ = machine.handle(.present(options.mode ?? .shut), settings: options.settings)
        let visible = machine.visible, main = machine.main, mode = machine.presentation.mode, isOpen = mode != .shut
        let bar = BarView(barHeight: metrics.barHeight, scale: options.scale)
        bar.show(Ordering.bar(visible, content: builder.content), isPlaying: false)
        bar.freeze(tick: options.tick)

        let hovering = options.isHovering && !isOpen
        let width = SizeRules.openWidth(
            mode: mode, sideWidth: bar.sideWidth, cameraWidth: metrics.cameraWidth, screenWidth: metrics.screenWidth
        )
        panel.update(machine.presentation, visible: visible)
        let highest = options.height ?? (PixelSize.limit / options.scale).rounded(.down) - 17, limit = max(0, highest - metrics.barHeight - 40)
        let panelHeight = isOpen ? panel.height(mode: mode, width: width, limit: limit) : 0
        let size = SizeRules.island(
            mode: mode, magnification: hovering ? options.settings.hover.magnification : 1, sideWidth: bar.sideWidth,
            cameraWidth: metrics.cameraWidth, barHeight: metrics.barHeight, screenWidth: metrics.screenWidth, panelHeight: panelHeight
        )

        var scene = LightScene(
            screenWidth: metrics.screenWidth, islandWidth: size.width, islandHeight: size.height, barHeight: metrics.barHeight
        )
        scene.isOpen = isOpen
        scene.isHovering = hovering
        scene.motion = main.spec.motion
        scene.progress = builder.content(of: main).progress ?? 0.5
        let colors = builder.content(of: main).lightColors ?? [main.spec.color]
        scene.colors = main == .idle && hovering ? [Palette.white] : colors
        // The same picture every time.
        let seed = (0..<120).map { (Double($0) * 0.618034).truncatingRemainder(dividingBy: 1) }
        var queue = BurstQueue()
        if let burst = options.burst { queue.fire(count: 1, effect: burst, colors: colors, nowMs: 0, seed: { seed }) }
        let frame = LightComposer.frame(scene, options.settings.light(reduceMotion: false), bursts: &queue, nowMs: options.timeMs, hoverSeed: seed)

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
            context.saveGState()
            context.translateBy(x: 0, y: metrics.barHeight)
            draw(panel.view, size: CGSize(width: size.width, height: panelHeight), in: context)
            context.restoreGState()
        }
        bar.frame = CGRect(x: 0, y: 0, width: size.width, height: size.height)
        bar.arrange(viewWidth: size.width, barWidth: size.barWidth, scale: size.barScale)
        bar.render(in: context)
        try write(context, to: path)
    }

    /// Views are drawn only in a window, so they get one that is never shown.
    private static func draw(_ view: NSView, size: CGSize, in context: CGContext) {
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        view.wantsLayer = true
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
        context.clip(to: CGRect(origin: .zero, size: size))
        view.layer?.render(in: context)
    }

    private static func makeContext(_ size: CGSize, scale: Double) throws -> CGContext {
        guard let pixels = PixelSize(size, scale: scale) else { throw LaunchOptions.pictureTooLarge }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
            data: nil, width: pixels.width, height: pixels.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { throw LaunchOptions.Problem(message: "a picture of this size cannot be made") }
        context.translateBy(x: 0, y: Double(pixels.height))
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
