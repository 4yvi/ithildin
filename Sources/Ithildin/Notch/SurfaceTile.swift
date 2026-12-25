import AppKit
import IOSurface
import LightCore

/// A place in the picture, painted straight into shared memory: nothing is copied on the way to the screen and only
/// what was painted before is wiped.
@MainActor
final class SurfaceBuffer {
    let surface: IOSurface
    private let context: CGContext
    private let canvas: PixelCanvas
    private let screenWidth: Double
    private let island: LightRenderer.IslandStyle
    private var painted: Painted

    init?(frame: CGRect, scale: Double, screenWidth: Double, island: LightRenderer.IslandStyle) {
        guard let size = PixelSize(frame.size, scale: scale) else { return nil }
        let width = size.width, height = size.height
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let surface = IOSurface(properties: [
            .width: width, .height: height, .bytesPerElement: 4, .pixelFormat: kCVPixelFormatType_32BGRA
        ]), let context = CGContext(
            data: surface.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: surface.bytesPerRow,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        // By name: a full description would be parsed again on every frame.
        IOSurfaceSetValue(unsafeBitCast(surface, to: IOSurfaceRef.self), kIOSurfaceColorSpace, CGColorSpace.sRGB)
        context.translateBy(x: 0, y: Double(height))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -frame.minX, y: -frame.minY)
        self.surface = surface
        self.context = context
        self.screenWidth = screenWidth
        self.island = island
        canvas = PixelCanvas(
            base: surface.baseAddress, bytesPerRow: surface.bytesPerRow, width: width, height: height, scale: scale, origin: frame.origin
        )
        painted = Painted(frame: frame)
    }

    func paint(_ list: [Primitive]) {
        surface.lock(options: [], seed: nil)
        painted.wipe(canvas)
        painted = Painted(frame: painted.frame)
        for primitive in list {
            var isInside = false
            LightRenderer.touched(by: primitive, screenWidth: screenWidth) { if painted.add($0) { isInside = true } }
            if isInside { LightRenderer.draw(primitive, in: context, canvas: canvas, screenWidth: screenWidth, island: island) }
        }
        context.flush()
        surface.unlock(options: [], seed: nil)
    }
}

/// What has been painted, by columns: hundreds of small strokes are wiped with a few dozen rectangles.
private struct Painted {
    private static let step = 24.0
    let frame: CGRect
    private var columns: [(top: Double, bottom: Double)]

    init(frame: CGRect) {
        self.frame = frame
        columns = Array(repeating: (.infinity, -.infinity), count: Int((frame.width / Self.step).rounded(.up)))
    }

    /// False when the rectangle lies outside.
    mutating func add(_ rect: CGRect) -> Bool {
        let rect = rect.intersection(frame)
        if rect.isEmpty { return false }
        let first = Int((rect.minX - frame.minX) / Self.step)
        let last = min(columns.count - 1, Int((rect.maxX - frame.minX) / Self.step))
        for index in min(first, last)...last {
            columns[index].top = min(columns[index].top, rect.minY)
            columns[index].bottom = max(columns[index].bottom, rect.maxY)
        }
        return true
    }

    func wipe(_ canvas: PixelCanvas) {
        var index = 0
        while index < columns.count {
            let column = columns[index], first = index
            // Neighbours of the same height go together.
            while index < columns.count, columns[index] == column { index += 1 }
            if column.top >= column.bottom { continue }
            canvas.wipe(CGRect(
                x: frame.minX + Double(first) * Self.step, y: column.top, width: Double(index - first) * Self.step,
                height: column.bottom - column.top
            ))
        }
    }
}

/// A layer whose picture is new on every tick.
@MainActor
final class SurfaceTile {
    let layer = CALayer()
    let frame: CGRect
    private let scale: Double
    private let screenWidth: Double
    private let island: LightRenderer.IslandStyle
    private var buffers: [SurfaceBuffer] = []
    private var shown: [Primitive] = []

    init(frame: CGRect, scale: Double, screenWidth: Double, island: LightRenderer.IslandStyle = .fill) {
        self.frame = frame
        self.scale = scale
        self.screenWidth = screenWidth
        self.island = island
        layer.frame = frame
        layer.contentsScale = scale
        layer.actions = ["contents": NSNull(), "opacity": NSNull()]
    }

    func show(_ list: [Primitive]) {
        // The same picture is on the screen already.
        if list == shown { return }
        let isVisible = list.contains { primitive in
            var isInside = false
            LightRenderer.touched(by: primitive, screenWidth: screenWidth) { if $0.intersects(frame) { isInside = true } }
            return isInside
        }
        if !isVisible {
            if layer.contents != nil { layer.contents = nil }
            shown = list
            return
        }
        guard let buffer = freeBuffer() else { return }
        buffer.paint(list)
        layer.contents = buffer.surface
        shown = list
    }

    /// One that is not on the screen. Three are enough: shown, waiting and being painted.
    private func freeBuffer() -> SurfaceBuffer? {
        let shown = layer.contents as? IOSurface
        if let buffer = buffers.first(where: { $0.surface !== shown && !$0.surface.isInUse }) { return buffer }
        if buffers.count < 4, let buffer = SurfaceBuffer(frame: frame, scale: scale, screenWidth: screenWidth, island: island) {
            buffers.append(buffer)
            return buffer
        }
        return buffers.first { $0.surface !== shown }
    }
}

/// The picture cut in two: a strip along the top of the screen and, when the panel is open, the space around it.
/// Most of the time the light touches only the strip.
@MainActor
final class SurfaceTiles {
    let layer = CALayer()
    private let screenWidth, scale: Double
    private let island: LightRenderer.IslandStyle
    private let strip: SurfaceTile
    private var around: SurfaceTile?

    static let stripHeight = 128.0
    static let margin = 100.0

    init(screenWidth: Double, scale: Double, island: LightRenderer.IslandStyle = .fill) {
        self.screenWidth = screenWidth
        self.scale = scale
        self.island = island
        let frame = CGRect(x: 0, y: 0, width: screenWidth, height: Self.stripHeight)
        strip = SurfaceTile(frame: frame, scale: scale, screenWidth: screenWidth, island: island)
        layer.addSublayer(strip.layer)
        layer.actions = ["opacity": NSNull(), "sublayers": NSNull()]
    }

    /// `target` is the size the notch is moving to, so that the tile is made once and not on every tick.
    func show(_ list: [Primitive], target: CGSize) {
        strip.show(list)
        let bottom = target.height + 90
        if bottom > Self.stripHeight + 1 {
            let width = min(screenWidth, target.width + 2 * Self.margin)
            let frame = CGRect(
                x: ((screenWidth - width) / 2).rounded(), y: Self.stripHeight, width: width,
                height: (bottom - Self.stripHeight).rounded(.up)
            )
            if around.map({ !$0.frame.contains(frame) }) ?? true {
                around?.layer.removeFromSuperlayer()
                let tile = SurfaceTile(frame: frame, scale: scale, screenWidth: screenWidth, island: island)
                layer.addSublayer(tile.layer)
                around = tile
            }
        }
        around?.show(list)
    }

    /// Gives the memory of the open panel back.
    func trim() {
        around?.layer.removeFromSuperlayer()
        around = nil
    }
}
