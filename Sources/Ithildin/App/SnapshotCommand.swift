import AppKit
import HintCore
import ImageIO
import IthildinKit
import LightCore
import NotchCore
import PixelCore
import SwiftUI
import UniformTypeIdentifiers

/// Paints the top of a screen into a file with the same code that paints the real one. Needs no permission.
@MainActor
enum SnapshotCommand {
    static func run(_ options: LaunchOptions, path: String) throws {
        if options.reader != nil { return try paintReader(options, path: path) }
        if options.section != nil { return try paintSettings(options, path: path) }
        try options.checkPictureSize()
        let zoom = options.settings.zoom
        let metrics = NotchMetrics(
            screenWidth: options.screenWidth, cameraWidth: options.cameraWidth, barHeight: options.barHeight, scale: options.scale
        ).zoomed(zoom)
        var scenery = options.scene
        scenery.isFrozen = true
        let world = DemoWorld(scenery)
        world.hintSettings = options.settings.hints
        world.isRussian = options.settings.language == .ru
        let model = IslandModel(services: world.services, settings: options.settings), builder = model.builder
        let panel = PanelHost(
            model: model, dayOffset: options.dayOffset(model), selected: options.selectedEvent(model), recordingsShown: options.recordingsShown,
            frozenMs: Double(options.tick) * PixelClock.tickMs
        )
        // The same rules as on the screen, only without the clock.
        var machine = NotchMachine()
        _ = machine.handle(.activity(world.active, byUser: false), settings: options.settings)
        _ = machine.handle(.present(options.mode ?? .shut), settings: options.settings)
        let visible = machine.visible, main = machine.main, mode = machine.presentation.mode, isOpen = mode != .shut
        let bar = BarView(barHeight: metrics.barHeight, scale: metrics.pictureScale)
        bar.show(Ordering.bar(visible, content: builder.content), isPlaying: false)
        bar.freeze(tick: options.tick)
        let voice = voice(scenery)
        bar.show(voice)

        let hover = isOpen ? 0 : options.hovering ?? 0
        let width = SizeRules.openWidth(
            mode: mode, sideWidth: bar.sideWidth, cameraWidth: metrics.cameraWidth, screenWidth: metrics.screenWidth
        )
        panel.update(machine.presentation, visible: visible)
        panel.show(voice)
        let highest = options.height.map { $0 / zoom } ?? (PixelSize.limit / metrics.pictureScale).rounded(.down) - 17, limit = max(0, highest - metrics.barHeight - 40)
        let panelHeight = isOpen ? panel.height(mode: mode, width: width, limit: limit) : 0
        let size = SizeRules.island(
            mode: mode, magnification: 1 + (options.settings.hover.magnification - 1) * hover, sideWidth: bar.sideWidth,
            cameraWidth: metrics.cameraWidth, barHeight: metrics.barHeight, screenWidth: metrics.screenWidth, panelHeight: panelHeight
        )

        var scene = LightScene(
            screenWidth: metrics.screenWidth, islandWidth: size.width, islandHeight: size.height, barHeight: metrics.barHeight
        )
        scene.isOpen = isOpen
        scene.hover = hover
        var light = options.settings.light(reduceMotion: false)
        let content = builder.content(of: main), shine = options.settings.shine(of: main, content: content)
        shine.light(&scene, &light)
        if main == .idle && hover > 0 { scene.colors = [Palette.white] }
        // The same picture every time.
        let seed = (0..<120).map { (Double($0) * 0.618034).truncatingRemainder(dividingBy: 1) }
        var queue = BurstQueue()
        if let burst = options.burst {
            queue.fire(count: 1, effect: burst, colors: options.settings.burstColors(of: main, content: content), nowMs: 0, seed: { seed })
        }
        let frame = LightComposer.frame(scene, light, bursts: &queue, nowMs: options.timeMs, hoverSeed: seed)

        let cards = hintCards(model, screenWidth: options.screenWidth)
        // The cards begin under the menu bar of the screen, whatever the size of the notch.
        let top = options.barHeight + CardMetrics.underBar, bottom = cards.last.map { top + $0.frame.maxY + 40 } ?? 0
        let canvas = CGSize(width: options.screenWidth, height: options.height ?? max(((size.height + 90) * zoom).rounded(.up), bottom))
        let context = try makeContext(canvas, scale: options.scale)
        guard Backdrop.draw(options.backdrop, in: context, size: canvas) else {
            throw LaunchOptions.Problem(message: "cannot read \(options.backdrop)")
        }
        guard let base = context.data else { return }
        let left = options.screenWidth - CardMetrics.margin - (cards.first?.frame.width ?? 0)
        shade(cards.map { $0.frame.offsetBy(dx: left, dy: top) }, in: context, scale: options.scale, canvas: canvas)
        for card in cards {
            context.saveGState()
            context.translateBy(x: left, y: top + card.frame.minY)
            draw(card, size: card.frame.size, in: context)
            context.restoreGState()
        }
        // From here on in points of the notch.
        context.scaleBy(x: zoom, y: zoom)
        let pixels = PixelCanvas(
            base: base, bytesPerRow: context.bytesPerRow, width: context.width, height: context.height, scale: metrics.pictureScale, origin: .zero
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

    /// The shadow the system draws around the window: never on a card.
    private static func shade(_ cards: [CGRect], in context: CGContext, scale: Double, canvas: CGSize) {
        if cards.isEmpty { return }
        let shapes = CGMutablePath(), outside = CGMutablePath()
        for card in cards { shapes.addRoundedRect(in: card, cornerWidth: CardMetrics.radius, cornerHeight: CardMetrics.radius) }
        outside.addRect(CGRect(origin: .zero, size: canvas))
        outside.addPath(shapes)
        context.saveGState()
        context.addPath(outside)
        context.clip(using: .evenOdd)
        context.setShadow(offset: CGSize(width: 0, height: -14 * scale), blur: 34 * scale, color: CGColor(gray: 0, alpha: 0.53))
        context.addPath(shapes)
        context.setFillColor(gray: 0, alpha: 1)
        context.fillPath()
        context.restoreGState()
    }

    /// The stack as the real window has it, without the window.
    private static func hintCards(_ model: IslandModel, screenWidth: Double) -> [HintCardView] {
        let cards = model.services.hints.cards, width = CardMetrics.width(screenWidth: screenWidth)
        let style = CardStyle(settings: model.settings, services: model.services)
        let views = cards.map { HintCardView($0, style: style, width: width, isStill: true) }
        // A screen of 16 by 10.
        let layout = StackLayout.arrange(
            heights: views.map(\.height), folded: views.map(\.foldedHeight), available: screenWidth * 0.625 - 60, pinned: Set(cards.indices.filter { cards[$0].isPinned })
        )
        return layout.places.map { place in
            let view = views[place.index]
            view.isFolded = place.isFolded
            view.frame = CGRect(x: 0, y: place.y, width: width, height: place.height)
            return view
        }
    }

    /// Two seconds into the talk. Both speak when nothing else is said.
    private static func voice(_ scene: DemoWorld.Scene) -> VoicePicture {
        var scene = scene, meter = VoiceMeter()
        if scene.myVoice == nil && scene.theirVoice == nil { (scene.myVoice, scene.theirVoice) = (0.8, 0.8) }
        let world = DemoWorld(scene)
        for beat in 0...24 {
            let seconds = Double(beat) * VoiceBeat.interval
            meter.hear(world.voices(at: seconds), nowMs: seconds * 1000)
        }
        return meter.picture
    }

    private static func paintSettings(_ options: LaunchOptions, path: String) throws {
        let model = SettingsModel(island: island(options))
        if let section = options.section { model.open(section) }
        model.tab = options.effectTab
        model.search = options.search
        var size = SettingsWindowController.size
        (size.width, size.height) = (options.width ?? size.width, options.height ?? size.height)
        try paintWindow(SettingsView(model: model).environment(\.frozenMs, options.timeMs), size: size, options, path: path)
    }

    private static func paintReader(_ options: LaunchOptions, path: String) throws {
        let island = island(options), model = ReaderModel(island: island)
        if let text = options.reader { model.open(text, of: options.recordingID(island) ?? "") }
        // The text comes from another thread.
        while model.isLoading { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
        let usual = ReaderWindowController.size, size = CGSize(width: options.width ?? usual.width, height: options.height ?? usual.height)
        try paintWindow(ReaderView(model: model), size: size, options, path: path)
    }

    private static func island(_ options: LaunchOptions) -> IslandModel {
        var scenery = options.scene
        scenery.isFrozen = true
        let world = DemoWorld(scenery)
        world.hintSettings = options.settings.hints
        world.isRussian = options.settings.language == .ru
        return IslandModel(services: options.hasNoServices ? NoServices.make() : world.services, settings: options.settings)
    }

    /// A window over a wallpaper. The real one lies on Liquid Glass, which only the screen can show: here the wallpaper is
    /// blurred and tinted instead.
    private static func paintWindow(_ content: some View, size: CGSize, _ options: LaunchOptions, path: String) throws {
        let margin = 40.0, canvas = CGSize(width: size.width + 2 * margin, height: size.height + 2 * margin)
        let context = try makeContext(canvas, scale: options.scale), behind = try makeContext(canvas, scale: options.scale)
        guard Backdrop.draw(options.backdrop, in: context, size: canvas), Backdrop.draw(options.backdrop, in: behind, size: canvas) else {
            throw LaunchOptions.Problem(message: "cannot read \(options.backdrop)")
        }
        let frame = CGRect(origin: CGPoint(x: margin, y: margin), size: size)
        let shape = CGPath(roundedRect: frame, cornerWidth: Look.windowRadius, cornerHeight: Look.windowRadius, transform: nil)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -26 * options.scale), blur: 70 * options.scale, color: CGColor(gray: 0, alpha: 0.53))
        context.addPath(shape)
        context.setFillColor(gray: 0, alpha: 1)
        context.fillPath()
        context.restoreGState()
        context.saveGState()
        context.addPath(shape)
        context.clip()
        if let glass = blurred(behind, radius: 5 * options.scale) {
            context.saveGState()
            context.translateBy(x: 0, y: canvas.height)
            context.scaleBy(x: 1, y: -1)
            context.draw(glass, in: CGRect(origin: .zero, size: canvas))
            context.restoreGState()
        }
        context.setFillColor(red: Look.tint.r, green: Look.tint.g, blue: Look.tint.b, alpha: Look.tint.a)
        context.fill(frame)
        context.translateBy(x: margin, y: margin)
        let view = NSHostingView(rootView: content)
        view.sizingOptions = []
        draw(view, size: frame.size, in: context)
        context.restoreGState()
        try write(context, to: path)
    }

    private static func blurred(_ context: CGContext, radius: Double) -> CGImage? {
        guard let image = context.makeImage() else { return nil }
        let picture = CIImage(cgImage: image)
        let soft = picture.clampedToExtent().applyingGaussianBlur(sigma: radius)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.25]).cropped(to: picture.extent)
        return CIContext().createCGImage(soft, from: picture.extent, format: .BGRA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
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
